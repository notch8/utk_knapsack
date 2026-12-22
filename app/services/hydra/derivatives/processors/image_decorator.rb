# frozen_string_literal: true

require 'open3'

# OVERRIDE Hydra::Derivatives 4.1.0 Processors::Image#selected_layers, #load_image_transformer, #create_resized_image_with_libvips: keeps the source alive; shrinks JP2s and libvips thumbnails on load.
#   Remove once samvera/hydra-derivatives#268, samvera/hydra-derivatives#270 and samvera/hydra-derivatives#272 are released.
module Hydra
  module Derivatives
    module Processors
      module ImageDecorator
        class Jp2DecodeError < StandardError; end

        JP2_DECODER_LIMITS = { rlimit_as: 2 * 1024**3, rlimit_cpu: 60 }.freeze

        def self.prepended(base)
          # Magic bytes of a JP2 file and of a bare J2K codestream.
          base.class_attribute :jp2_signatures, default: ["\x00\x00\x00\x0CjP  \r\n\x87\n".b, "\xFF\x4F\xFF\x51".b].freeze
        end

        protected

        # A full-size decode of a 6000x4470 JP2 took ~62s and ~1.1GiB for a thumbnail; a reduced level takes ~0.7s.
        def load_image_transformer
          level = jp2_reduction_level
          return super unless level&.positive?

          Dir.mktmpdir do |dir|
            reduced = File.join(dir, 'reduced.tif')
            output, status = Open3.capture2e('opj_decompress', '-i', source_path, '-o', reduced, '-r', level.to_s, **JP2_DECODER_LIMITS)
            # ImageMagick decodes JP2s with OpenJPEG too, without these limits, so don't fall back to it.
            raise Jp2DecodeError, "opj_decompress failed (#{status}): #{output.lines.last(5).join}" unless status.success?

            MiniMagick::Image.open(reduced)
          end
        end

        # Vips::Image.thumbnail reads the file itself, so it can shrink on load, e.g. decode a JP2's reduced resolution.
        def create_resized_image_with_libvips
          return create_image unless size

          width, height, option = size.match(/(\d+)x(\d+)(.)?/).captures.then { |w, h, o| [w.to_i, h.to_i, o] }
          page = vips_pdf_page
          source = page ? "#{source_path}[page=#{page}]" : source_path
          return create_image unless vips_resizes?(Vips::Image.new_from_file(source), width, height, option)

          options = option == '!' ? { height:, size: :force } : { height: }
          write_image_with_vips(Vips::Image.thumbnail(source, width, **options), directives)
        end

        private

        # ImageMagick's > and < geometry flags. libvips 8.16 and earlier mis-size JP2s with size: :down or :up, so they're checked here.
        def vips_resizes?(image, width, height, option)
          case option
          when '>' then image.width > width || image.height > height
          when '<' then image.width < width && image.height < height
          else true
          end
        end

        # Vips specifies PDF layers at load time.
        def vips_pdf_page
          layer = directives.fetch(:layer, false)
          layer if layer && Vips::Image.new_from_file(source_path).get('vips-loader') == 'pdfload'
        end

        def selected_layers(image)
          @source_image = image
          super
        end

        # The smallest stored level that's still at least 2x the resize output on both sides, so the resize still downsamples.
        def jp2_reduction_level
          return unless Hydra::Derivatives::ImageService.processor == :imagemagick && size && jp2_source?

          geometry = jp2_geometry
          return unless geometry

          output_width, output_height = resize_output_size(*jp2_reduced_size(geometry, 0))
          return unless output_width

          (geometry.last - 1).downto(1).find do |level|
            width, height = jp2_reduced_size(geometry, level)
            width >= 2 * output_width && height >= 2 * output_height
          end
        end

        # ImageMagick's output size for W, xH or WxH, optionally with >; nil for any other geometry.
        def resize_output_size(width, height)
          box_width, box_height = size.match(/\A(\d+)?(?:x(\d+))?>?\z/)&.captures
          scale = [box_width && box_width.to_f / width, box_height && box_height.to_f / height].compact.min
          [[width * scale, 1].max, [height * scale, 1].max] if scale
        end

        # OpenJPEG halves the image's reference grid at each level, rounding up.
        def jp2_reduced_size(geometry, level)
          x0, y0, x1, y1 = geometry
          divisor = 2**level
          [x1.fdiv(divisor).ceil - x0.fdiv(divisor).ceil, y1.fdiv(divisor).ceil - y0.fdiv(divisor).ceil]
        end

        def jp2_source?
          header = File.binread(source_path, 12).to_s
          jp2_signatures.any? { |signature| header.start_with?(signature) }
        end

        # The image area's corners and resolution count; nil when the header is unusable.
        def jp2_geometry
          output, status = Open3.capture2e('opj_dump', '-i', source_path, **JP2_DECODER_LIMITS)
          return unless status.success?

          origin = output.match(/x0=(\d+), y0=(\d+)/)
          extent = output.match(/x1=(\d+), y1=(\d+)/)
          resolutions = output[/numresolutions=(\d+)/, 1].to_i
          return unless origin && extent

          x0, y0, x1, y1 = [origin[1], origin[2], extent[1], extent[2]].map(&:to_i)
          [x0, y0, x1, y1, resolutions] if x1 > x0 && y1 > y0 && resolutions.positive?
        end
      end
    end
  end
end

Hydra::Derivatives::Processors::Image.prepend(Hydra::Derivatives::Processors::ImageDecorator)

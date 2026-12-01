# frozen_string_literal: true

require 'open3'

# OVERRIDE Hydra::Derivatives 4.1.0 Hydra::Derivatives::Processors::Image#selected_layers, #load_image_transformer: keep the source image alive mid-conversion; open JP2s at a reduced resolution.
#   Remove once samvera/hydra-derivatives#268 and samvera/hydra-derivatives#270 are released.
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

        private

        def selected_layers(image)
          @source_image = image
          super
        end

        # Each level halves both sides; stop one level early so the final resize still downsamples at least 2x.
        def jp2_reduction_level
          return unless Hydra::Derivatives::ImageService.processor == :imagemagick && size && jp2_source?

          width, height, resolutions = jp2_geometry
          return unless resolutions

          target_width, target_height = size.scan(/\d+/).map(&:to_i)
          scale = [target_width.to_f / width, target_height.to_f / height].min
          return 0 if scale >= 1

          (Math.log2(1 / scale).floor - 1).clamp(0, resolutions - 1)
        end

        def jp2_source?
          header = File.binread(source_path, 12).to_s
          jp2_signatures.any? { |signature| header.start_with?(signature) }
        end

        # Nil when the header is unusable; the full image is decoded as before.
        def jp2_geometry
          output, status = Open3.capture2e('opj_dump', '-i', source_path, **JP2_DECODER_LIMITS)
          return unless status.success?

          origin = output.match(/x0=(\d+), y0=(\d+)/)
          extent = output.match(/x1=(\d+), y1=(\d+)/)
          resolutions = output[/numresolutions=(\d+)/, 1].to_i
          return unless origin && extent

          width = extent[1].to_i - origin[1].to_i
          height = extent[2].to_i - origin[2].to_i
          [width, height, resolutions] if width.positive? && height.positive? && resolutions.positive?
        end
      end
    end
  end
end

Hydra::Derivatives::Processors::Image.prepend(Hydra::Derivatives::Processors::ImageDecorator)

# frozen_string_literal: true

require 'open3'

# OVERRIDE Hydra::Derivatives 4.1.0 Hydra::Derivatives::Processors::Image#selected_layers, #load_image_transformer: keep the source image alive mid-conversion; open JP2s at a reduced resolution.
#   Keep: not fixed upstream.
module Hydra
  module Derivatives
    module Processors
      module ImageDecorator
        JP2_SIGNATURES = ["\x00\x00\x00\x0CjP  \r\n\x87\n".b, "\xFF\x4F\xFF\x51".b].freeze

        protected

        # A full-size decode of a 4000x6000 JP2 took ~48s and ~1GiB for a 200x150 thumbnail; a reduced level takes ~0.2s.
        def load_image_transformer
          level = jp2_reduction_level
          return super unless level&.positive?

          Dir.mktmpdir do |dir|
            reduced = File.join(dir, 'reduced.tif')
            _output, status = Open3.capture2e('opj_decompress', '-i', source_path, '-o', reduced, '-r', level.to_s)
            return super unless status.success?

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
          header = File.binread(source_path, 12)
          header.present? && JP2_SIGNATURES.any? { |signature| header.start_with?(signature) }
        rescue SystemCallError
          false
        end

        def jp2_geometry
          output, status = Open3.capture2e('opj_dump', '-i', source_path)
          return unless status.success?

          origin = output.match(/x0=(\d+), y0=(\d+)/)
          extent = output.match(/x1=(\d+), y1=(\d+)/)
          resolutions = output[/numresolutions=(\d+)/, 1]
          return unless origin && extent && resolutions

          [extent[1].to_i - origin[1].to_i, extent[2].to_i - origin[2].to_i, resolutions.to_i]
        end
      end
    end
  end
end

Hydra::Derivatives::Processors::Image.prepend(Hydra::Derivatives::Processors::ImageDecorator)

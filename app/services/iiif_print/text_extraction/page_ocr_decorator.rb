# frozen_string_literal: true

require 'open3'

# OVERRIDE IiifPrint 3.3.0 IiifPrint::TextExtraction::PageOCR#preprocess_image: grays and blurs the OCR input with libvips instead of ImageMagick.
#   Remove once notch8/iiif_print#438 is released, and set IiifPrint.config.ocr_preprocess_vips_blur_sigma = 1 instead.
module IiifPrint
  module TextExtraction
    module PageOcrDecorator
      class PreprocessError < StandardError; end

      private

      # Same grayscale and 1px blur as ocr_preprocess_options; on a 192 MP JP2 it took 2.4s and +455 MiB vs ImageMagick's 121s and +2 GiB.
      def preprocess_image
        tool = IiifPrint::ImageTool.new(@path)
        return if tool.metadata[:color] == 'monochrome' && !jp2?(tool)

        @path = vips_gray_and_blur(jp2: jp2?(tool))
      rescue PreprocessError, SystemCallError => e
        Rails.logger.warn("[PageOCR] libvips preprocessing failed, using ImageMagick: #{e.message}")
        super
      end

      def jp2?(tool)
        tool.metadata[:content_type] == 'image/jp2'
      end

      def vips_gray_and_blur(jp2:)
        dir = Dir.mktmpdir
        source = jp2 ? File.join(dir, 'intermediate.tif') : @path
        run('opj_decompress', '-i', @path, '-o', source) if jp2
        run('vips', 'colourspace', source, File.join(dir, 'gray.v'), 'b-w')
        run('vips', 'gaussblur', File.join(dir, 'gray.v'), File.join(dir, 'ocr-interim.tif'), '1')
        File.join(dir, 'ocr-interim.tif')
      rescue PreprocessError, SystemCallError
        FileUtils.rm_rf(dir) if dir
        raise
      ensure
        FileUtils.rm_f([File.join(dir, 'intermediate.tif'), File.join(dir, 'gray.v')]) if dir
      end

      def run(*cmd)
        output, status = Open3.capture2e(*cmd.map(&:to_s))
        raise PreprocessError, "#{cmd.first(2).join(' ')} failed (#{status}): #{output.lines.last(3).join}" unless status.success?
      end
    end
  end
end

IiifPrint::TextExtraction::PageOCR.prepend(IiifPrint::TextExtraction::PageOcrDecorator)

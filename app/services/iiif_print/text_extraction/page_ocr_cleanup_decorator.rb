# frozen_string_literal: true

# OVERRIDE IiifPrint 3.3.0 IiifPrint::TextExtraction::PageOCR#load_words, #run_ocr: deletes the preprocessed image and the hOCR output once the words are read.
#   Remove once notch8/iiif_print#439 is released.
module IiifPrint
  module TextExtraction
    module PageOcrCleanupDecorator
      def run_ocr(*)
        @hocr_path = super
      end

      def load_words
        source = @path
        super
        identify
      ensure
        scratch = [@hocr_path, (@path unless @path == source)].compact.map { |file| File.dirname(file) }
        FileUtils.rm_rf(scratch.select { |dir| File.dirname(dir) == Dir.tmpdir })
        @path = source
        @hocr_path = nil
      end
    end
  end
end

IiifPrint::TextExtraction::PageOCR.prepend(IiifPrint::TextExtraction::PageOcrCleanupDecorator)

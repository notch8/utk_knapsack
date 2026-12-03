# frozen_string_literal: true

require 'rails_helper'

RSpec.describe IiifPrint::TextExtraction::PageOcrCleanupDecorator do
  let(:jp2) { HykuKnapsack::Engine.root.join('spec', 'fixtures', 'images', 'page.jp2').to_s }
  let(:ocr) { IiifPrint::TextExtraction::PageOCR.new(jp2, additional_tesseract_options: nil) }
  let(:scratch) { [] }

  around do |example|
    tessdata = ENV.fetch('TESSDATA_PREFIX', nil)
    ENV['TESSDATA_PREFIX'] = '/usr/share/tesseract-ocr/5/tessdata'
    example.run
  ensure
    ENV['TESSDATA_PREFIX'] = tessdata
  end

  before do
    allow(ocr).to receive(:run_ocr).and_wrap_original { |original| original.call.tap { |hocr| scratch << File.dirname(hocr) } }
    allow(ocr).to receive(:preprocess_image).and_wrap_original do |original|
      original.call
      scratch << File.dirname(ocr.path)
    end
  end

  it 'deletes the preprocessed image and the hOCR once the words are read' do
    ocr.words

    expect(scratch.size).to eq 2
    expect(scratch).to all(satisfy { |dir| !File.exist?(dir) })
    expect(ocr.path).to eq jp2
  end

  it 'still reports the page size for the word coordinates' do
    ocr.words

    expect([ocr.width, ocr.height]).to all(be_positive)
    expect(JSON.parse(ocr.word_json)).to include('width' => ocr.width, 'height' => ocr.height)
  end

  it 'only deletes directories made directly in the temp directory' do
    nested = File.join(Dir.mktmpdir, 'kept')
    FileUtils.mkdir_p(nested)
    allow(ocr).to receive(:preprocess_image).and_wrap_original { ocr.path = File.join(nested, 'page.tif').tap { |path| FileUtils.cp(jp2, path) } }

    ocr.words

    expect(File).to exist(File.join(nested, 'page.tif'))
  ensure
    FileUtils.rm_rf(File.dirname(nested))
  end

  it 'deletes the scratch files when reading the hOCR fails' do
    allow(IiifPrint::TextExtraction::HOCRReader).to receive(:new).and_raise(RuntimeError, 'unreadable hOCR')

    expect { ocr.words }.to raise_error(RuntimeError, 'unreadable hOCR')
    expect(scratch.size).to eq 2
    expect(scratch).to all(satisfy { |dir| !File.exist?(dir) })
  end

  it 'passes a directory from load_words through to run_ocr' do
    upstream = Class.new do
      attr_accessor :path

      def load_words
        Dir.mktmpdir { |dir| run_ocr(dir) }
      end

      def run_ocr(dir)
        File.join(dir, 'output_html.hocr')
      end

      def identify; end
    end
    upstream.prepend(described_class)

    expect { upstream.new.load_words }.not_to raise_error
  end
end

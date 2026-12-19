# frozen_string_literal: true

require 'rails_helper'

RSpec.describe IiifPrint::TextExtraction::PageOcrDecorator do
  let(:jp2) { HykuKnapsack::Engine.root.join('spec', 'fixtures', 'images', 'page.jp2').to_s }

  def preprocessed_path(path)
    ocr = IiifPrint::TextExtraction::PageOCR.new(path)
    ocr.send(:preprocess_image)
    ocr.path
  end

  def header(path)
    Open3.capture2e('vipsheader', '-a', path).first
  end

  before { allow(Open3).to receive(:capture2e).and_call_original }

  it 'decodes a JP2 and grays and blurs it with libvips into an 8-bit TIFF' do
    path = preprocessed_path(jp2)

    expect(Open3).to have_received(:capture2e).with('vips', 'gaussblur', kind_of(String), path, '1')
    expect(header(path)).to include('bands: 1', 'format: uchar')
    expect(Dir.children(File.dirname(path))).to eq ['ocr-interim.tif']
  end

  it 'accepts a Pathname, as Hyrax passes for a file on disk' do
    expect(header(preprocessed_path(Pathname.new(jp2)))).to include('bands: 1', 'format: uchar')
  end

  it 'writes 8 bits per pixel for a 16-bit color TIFF' do
    Dir.mktmpdir do |dir|
      tiff = File.join(dir, 'deep.tif')
      MiniMagick::Tool::Convert.new { |convert| convert << '-size' << '64x48' << 'gradient:red-blue' << '-depth' << '16' << tiff }

      expect(header(preprocessed_path(tiff))).to include('bands: 1', 'format: uchar')
    end
  end

  it 'falls back to ImageMagick when libvips fails' do
    allow(Open3).to receive(:capture2e).with('vips', any_args).and_return(['vips: error', instance_double(Process::Status, success?: false, to_s: 'exit 1')])

    expect(preprocessed_path(jp2)).to end_with('monochrome-interim.tif')
  end

  it 'deletes its scratch directory when libvips fails' do
    allow(Open3).to receive(:capture2e).with('vips', any_args).and_return(['vips: error', instance_double(Process::Status, success?: false, to_s: 'exit 1')])
    scratch = []
    allow(Dir).to receive(:mktmpdir).and_wrap_original { |original, *args| original.call(*args).tap { |dir| scratch << dir } }

    preprocessed_path(jp2)

    expect(scratch.first).not_to be_nil
    expect(File).not_to exist(scratch.first)
  end
end

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe IiifPrint::ImageToolDecorator do
  let(:jp2) { HykuKnapsack::Engine.root.join('spec', 'fixtures', 'images', 'page.jp2').to_s }
  let(:tool) { IiifPrint::ImageTool.new(jp2) }
  let(:intermediates) { [] }

  before do
    allow(tool).to receive(:jp2_to_tiff).and_wrap_original { |original, *args| original.call(*args).tap { |path| intermediates << path } }
  end

  it 'deletes the intermediate TIFF once a JP2 is converted' do
    Dir.mktmpdir do |dir|
      destination = File.join(dir, 'page.tif')
      tool.convert(destination)

      expect(File.size(destination)).to be_positive
    end
    expect(intermediates.sole).to end_with('intermediate.tif')
    expect(File).not_to exist(File.dirname(intermediates.sole))
  end

  it 'deletes the intermediate directory when the JP2 decoder cannot run' do
    made = []
    allow(Dir).to receive(:mktmpdir).and_wrap_original { |original, *args| original.call(*args).tap { |dir| made << dir } }
    allow(tool).to receive(:`).and_raise(Errno::ENOENT, 'opj_decompress')

    expect { tool.convert(File.join(Dir.tmpdir, 'never.tif')) }.to raise_error(Errno::ENOENT)
    expect(made.sole).to start_with(Dir.tmpdir)
    expect(File).not_to exist(made.sole)
  end

  it 'deletes the intermediate TIFF when the conversion fails' do
    allow(tool).to receive(:convert_image).and_raise(RuntimeError, 'convert failed')

    expect { tool.convert(File.join(Dir.tmpdir, 'never.tif')) }.to raise_error(RuntimeError, 'convert failed')
    expect(File).not_to exist(File.dirname(intermediates.sole))
  end

  it 'leaves the intermediate to a convert that passes its own directory' do
    upstream = Class.new do
      def convert(_destination)
        Dir.mktmpdir { |dir| jp2_to_tiff('page.jp2', dir) }
      end

      private

      def jp2_to_tiff(_source, dir)
        File.join(dir, 'intermediate.tif')
      end
    end
    upstream.prepend(described_class)

    expect(upstream.new.convert('page.tif')).to end_with('/intermediate.tif')
  end
end

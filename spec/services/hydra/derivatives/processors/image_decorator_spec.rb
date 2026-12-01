# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Hydra::Derivatives::Processors::ImageDecorator do
  let(:jp2) { fixture_file_path('hyrax/image.jp2').to_s }
  let(:thumbnail) { Hyrax.config.derivative_options[:image].find { |output| output[:label] == :thumbnail } }
  let(:max_width) { thumbnail[:size][/\A\d+/].to_i }
  let(:max_height) { thumbnail[:size][/x(\d+)/, 1].to_i }
  let(:written) { StringIO.new }
  let(:output) { ->(io, _directives) { written.write(io.read) } }
  let(:collect_garbage_before_resizing) do
    Module.new do
      def size
        GC.start(full_mark: true, immediate_sweep: true)
        super
      end
    end
  end

  def thumbnail_dimensions_for(path)
    processor = Hydra::Derivatives::Processors::Image.new(path, thumbnail, output_file_service: output)
    processor.extend(collect_garbage_before_resizing)
    processor.process
    MiniMagick::Image.read(written.string).dimensions
  end

  it 'makes a JP2 thumbnail at the configured size when garbage collection runs mid-conversion' do
    width, height = thumbnail_dimensions_for(jp2)

    expect([width, height]).to satisfy { width <= max_width && height <= max_height && (width == max_width || height == max_height) }
  end

  context 'when a JP2 is much larger than the thumbnail' do
    let(:thumbnail) { { label: :thumbnail, format: 'jpg', size: '50x40>', layer: 0 } }

    before { allow(Open3).to receive(:capture2e).and_call_original }

    it 'decodes a reduced resolution level under the decoder limits' do
      width, height = thumbnail_dimensions_for(jp2)

      expect(Open3).to have_received(:capture2e)
        .with('opj_decompress', '-i', jp2, '-o', kind_of(String), '-r', '2', **described_class::JP2_DECODER_LIMITS)
      expect([width, height]).to satisfy { width <= max_width && height <= max_height && (width == max_width || height == max_height) }
    end

    it 'raises instead of decoding the full image when opj_decompress fails' do
      status = instance_double(Process::Status, success?: false, to_s: 'pid 1 exit 1')
      allow(Open3).to receive(:capture2e).with('opj_decompress', any_args).and_return(["[ERROR] bad codestream\n", status])
      allow(MiniMagick::Image).to receive(:open).and_call_original

      expect { thumbnail_dimensions_for(jp2) }.to raise_error(described_class::Jp2DecodeError, /bad codestream/)
      expect(MiniMagick::Image).not_to have_received(:open).with(jp2)
    end

    it 'decodes the full image when the JP2 header has no usable size' do
      dump = "x0=0, y0=0\nx1=0, y1=0\nnumresolutions=4\n"
      allow(Open3).to receive(:capture2e).with('opj_dump', any_args).and_return([dump, instance_double(Process::Status, success?: true)])

      width, height = thumbnail_dimensions_for(jp2)

      expect(Open3).not_to have_received(:capture2e).with('opj_decompress', any_args)
      expect([width, height]).to satisfy { width <= max_width && height <= max_height && (width == max_width || height == max_height) }
    end
  end

  it 'decodes a JP2 too small to reduce in full' do
    allow(Open3).to receive(:capture2e).and_call_original
    small = HykuKnapsack::Engine.root.join('spec', 'fixtures', 'images', 'page.jp2').to_s

    thumbnail_dimensions_for(small)

    expect(Open3).not_to have_received(:capture2e).with('opj_decompress', any_args)
  end

  it 'makes a TIFF thumbnail at the configured size when garbage collection runs mid-conversion' do
    Dir.mktmpdir do |dir|
      tiff = File.join(dir, 'image.tif')
      MiniMagick::Tool::Convert.new { |convert| convert << jp2 << tiff }

      width, height = thumbnail_dimensions_for(tiff)

      expect([width, height]).to satisfy { width <= max_width && height <= max_height && (width == max_width || height == max_height) }
    end
  end
end

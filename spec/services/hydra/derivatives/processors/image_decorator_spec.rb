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

  let(:thumbnail_dimensions_for) do
    lambda do |path|
      processor = Hydra::Derivatives::Processors::Image.new(path, thumbnail, output_file_service: output)
      processor.extend(collect_garbage_before_resizing)
      processor.process
      MiniMagick::Image.read(written.string).dimensions
    end
  end

  it 'makes a JP2 thumbnail at the configured size when garbage collection runs mid-conversion' do
    width, height = thumbnail_dimensions_for.call(jp2)

    expect([width, height]).to satisfy { width <= max_width && height <= max_height && (width == max_width || height == max_height) }
  end

  context 'when a JP2 is much larger than the thumbnail' do
    let(:thumbnail) { { label: :thumbnail, format: 'jpg', size: '50x40>', layer: 0 } }

    before { allow(Open3).to receive(:capture2e).and_call_original }

    it 'decodes a reduced resolution level under the decoder limits' do
      width, height = thumbnail_dimensions_for.call(jp2)

      expect(Open3).to have_received(:capture2e)
        .with('opj_decompress', '-i', jp2, '-o', kind_of(String), '-r', '2', **described_class::JP2_DECODER_LIMITS)
      expect([width, height]).to satisfy { width <= max_width && height <= max_height && (width == max_width || height == max_height) }
    end

    it 'raises instead of decoding the full image when opj_decompress fails' do
      status = instance_double(Process::Status, success?: false, to_s: 'pid 1 exit 1')
      allow(Open3).to receive(:capture2e).with('opj_decompress', any_args).and_return(["[ERROR] bad codestream\n", status])
      allow(MiniMagick::Image).to receive(:open).and_call_original

      expect { thumbnail_dimensions_for.call(jp2) }.to raise_error(described_class::Jp2DecodeError, /bad codestream/)
      expect(MiniMagick::Image).not_to have_received(:open).with(jp2)
    end

    it 'decodes the full image when the JP2 header has no usable size' do
      dump = "x0=0, y0=0\nx1=0, y1=0\nnumresolutions=4\n"
      allow(Open3).to receive(:capture2e).with('opj_dump', any_args).and_return([dump, instance_double(Process::Status, success?: true)])

      width, height = thumbnail_dimensions_for.call(jp2)

      expect(Open3).not_to have_received(:capture2e).with('opj_decompress', any_args)
      expect([width, height]).to satisfy { width <= max_width && height <= max_height && (width == max_width || height == max_height) }
    end
  end

  describe 'choosing a resolution level' do
    # [description, resize geometry, [x0, y0, x1, y1, resolutions], level]
    [
      ['a 27 MP scan', '200x150>', [0, 0, 6000, 4470, 6], 3],
      ['a wide scroll', '200x150>', [0, 0, 100_000, 500, 8], 7],
      ['a wide scroll with few levels', '200x150>', [0, 0, 100_000, 500, 6], 5],
      ['a tall scroll whose output is 1px wide', '200x150>', [0, 0, 500, 100_000, 10], 8],
      ['an image exactly 2x the output', '200x150', [0, 0, 800, 600, 4], 1],
      ['an image under 2x the output', '201x151', [0, 0, 800, 600, 4], nil],
      ['an image offset on its grid', '200x150', [1, 1, 801, 601, 4], 1],
      ['a height-only geometry', 'x150', [0, 0, 6000, 4470, 6], 3],
      ['a width-only geometry', '200', [0, 0, 6000, 4470, 6], 3],
      ['an enlarging geometry', '8000x8000>', [0, 0, 6000, 4470, 6], nil],
      ['a percentage', '50%', [0, 0, 6000, 4470, 6], nil],
      ['a forced size', '200x150!', [0, 0, 6000, 4470, 6], nil],
      ['a fill', '200x150^', [0, 0, 6000, 4470, 6], nil],
      ['an area', '@40000', [0, 0, 6000, 4470, 6], nil],
      ['an offset', '200x150+10+10', [0, 0, 6000, 4470, 6], nil]
    ].each do |description, geometry, (x0, y0, x1, y1, resolutions), level|
      it "picks #{level.inspect} for #{description} (#{geometry})" do
        dump = "x0=#{x0}, y0=#{y0}\nx1=#{x1}, y1=#{y1}\nnumresolutions=#{resolutions}\n"
        allow(Open3).to receive(:capture2e).with('opj_dump', any_args).and_return([dump, instance_double(Process::Status, success?: true)])

        expect(Hydra::Derivatives::Processors::Image.new(jp2, size: geometry).send(:jp2_reduction_level)).to eq level
      end
    end
  end

  it 'decodes a JP2 too small to reduce in full' do
    allow(Open3).to receive(:capture2e).and_call_original
    small = HykuKnapsack::Engine.root.join('spec', 'fixtures', 'images', 'page.jp2').to_s

    thumbnail_dimensions_for.call(small)

    expect(Open3).not_to have_received(:capture2e).with('opj_decompress', any_args)
  end

  context 'with libvips as the image processor' do
    let(:pdf) { HykuKnapsack::Engine.root.join('spec', 'fixtures', 'pdfs', 'portrait.pdf').to_s }

    # libvips 8.14 can't reopen a cached JP2 whose tiles are larger than the image, like page.jp2.
    around do |example|
      cache_max = Vips.cache_max
      Vips.cache_set_max(0)
      example.run
    ensure
      Vips.cache_set_max(cache_max)
    end

    before do
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with('IMAGE_PROCESSOR').and_return('libvips')
      allow(Vips::Image).to receive(:thumbnail).and_call_original
      allow(Vips::Image).to receive(:new_from_file).and_call_original
    end

    it 'shrinks a JP2 thumbnail on load' do
      width, height = thumbnail_dimensions_for.call(jp2)

      expect(Vips::Image).to have_received(:thumbnail).with(jp2, max_width, height: max_height)
      expect([width, height]).to satisfy { width <= max_width && height <= max_height && (width == max_width || height == max_height) }
    end

    it "loads a PDF thumbnail from the layer's page" do
      thumbnail_dimensions_for.call(pdf)

      expect(Vips::Image).to have_received(:thumbnail).with("#{pdf}[page=0]", max_width, height: max_height)
    end

    context 'without a size' do
      let(:thumbnail) { { label: :access, format: 'jpg' } }

      it 'loads the image at full size' do
        thumbnail_dimensions_for.call(jp2)

        expect(Vips::Image).to have_received(:new_from_file).with(jp2)
        expect(Vips::Image).not_to have_received(:thumbnail)
      end
    end

    context 'with a geometry suffix' do
      let(:thumbnail) { { label: :thumbnail, format: 'jpg', size: '50x40>' } }

      it 'shrinks a JP2 to fit, from a reduced resolution level' do
        width, height = thumbnail_dimensions_for.call(jp2)

        expect(Vips::Image).to have_received(:thumbnail).with(jp2, 50, height: 40)
        expect([width, height]).to satisfy { width <= 50 && height <= 40 && (width == 50 || height == 40) }
      end

      it 'leaves an image that already fits at full size' do
        small = HykuKnapsack::Engine.root.join('spec', 'fixtures', 'images', 'page.jp2').to_s

        expect(thumbnail_dimensions_for.call(small)).to eq [40, 30]
        expect(Vips::Image).not_to have_received(:thumbnail)
      end
    end
  end

  it 'makes a TIFF thumbnail at the configured size when garbage collection runs mid-conversion' do
    Dir.mktmpdir do |dir|
      tiff = File.join(dir, 'image.tif')
      MiniMagick::Tool::Convert.new { |convert| convert << jp2 << tiff }

      width, height = thumbnail_dimensions_for.call(tiff)

      expect([width, height]).to satisfy { width <= max_width && height <= max_height && (width == max_width || height == max_height) }
    end
  end
end

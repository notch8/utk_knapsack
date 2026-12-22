# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'config/initializers/3vips_loaders.rb' do
  let(:jp2) { HykuKnapsack::Engine.root.join('spec', 'fixtures', 'images', 'page.jp2').to_s }

  it 'lets libvips load PDFs' do
    pdf = HykuKnapsack::Engine.root.join('spec', 'fixtures', 'pdfs', 'portrait.pdf').to_s

    expect(Vips::Image.pdfload(pdf).width).to eq 612
  end

  it 'loads the same JPEG 2000 more than once' do
    path = HykuKnapsack::Engine.root.join('spec', 'fixtures', 'images', 'page.jp2').to_s

    expect { 2.times { Vips::Image.new_from_file(path).write_to_buffer('.jpg') } }.not_to raise_error
  end

  it 'leaves the other untrusted loaders blocked' do
    %i[matload svgload].each do |loader|
      expect { Vips::Image.public_send(loader, '/nonexistent') }
        .to raise_error(Vips::Error, /#{loader}: operation is blocked/)
    end
  end

  it 'lets libvips load JPEG 2000' do
    expect(Vips::Image.jp2kload(jp2).width).to eq 40
  end
end

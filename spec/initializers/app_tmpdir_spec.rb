# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'config/initializers/0app_tmpdir.rb' do
  let(:initializer) { HykuKnapsack::Engine.root.join('config', 'initializers', '0app_tmpdir.rb') }

  around do |example|
    mini_magick_tmpdir = MiniMagick.tmpdir
    example.run
  ensure
    MiniMagick.tmpdir = mini_magick_tmpdir
  end

  def load_with(tmp_mode:, env: {})
    stub_const('ENV', ENV.to_h.except('TMPDIR').merge(env))
    allow(File).to receive(:stat).and_call_original
    allow(File).to receive(:stat).with('/tmp').and_return(instance_double(File::Stat, world_writable?: (tmp_mode & 0o002).positive? ? tmp_mode : nil, sticky?: (tmp_mode & 0o1000).positive?))
    allow(FileUtils).to receive(:mkdir_p)
    load initializer
    ENV['TMPDIR']
  end

  it 'moves Ruby temp files into a private /tmp subdirectory when /tmp is world-writable without the sticky bit' do
    expect(load_with(tmp_mode: 0o2777)).to eq '/tmp/app'
    expect(FileUtils).to have_received(:mkdir_p).with('/tmp/app', mode: 0o700)
  end

  it 'moves MiniMagick, which read Dir.tmpdir when it was required, there too' do
    MiniMagick.tmpdir = '/app/samvera/hyrax-webapp'
    load_with(tmp_mode: 0o2777)

    expect(MiniMagick.tmpdir).to eq '/tmp/app'
  end

  it 'leaves a sticky /tmp alone' do
    MiniMagick.tmpdir = '/tmp'

    expect(load_with(tmp_mode: 0o1777)).to be_nil
    expect(FileUtils).not_to have_received(:mkdir_p)
    expect(MiniMagick.tmpdir).to eq '/tmp'
  end

  it 'leaves an explicit TMPDIR alone' do
    expect(load_with(tmp_mode: 0o2777, env: { 'TMPDIR' => '/scratch' })).to eq '/scratch'
    expect(FileUtils).not_to have_received(:mkdir_p)
  end

  it 'gives Ruby a usable Dir.tmpdir when /tmp is world-writable without the sticky bit' do
    root = Dir.mktmpdir
    existed = File.directory?('/tmp/app')
    File.chmod(0o2777, root)
    stub_const('ENV', ENV.to_h.except('TMPDIR'))
    allow(File).to receive(:stat).and_call_original
    allow(File).to receive(:stat).with('/tmp').and_return(File.stat(root))
    load initializer

    expect(Dir.tmpdir).to eq '/tmp/app'
    expect(File.stat('/tmp/app').mode & 0o777).to eq 0o700 unless existed
  ensure
    FileUtils.rm_rf(root)
    FileUtils.rm_rf('/tmp/app') unless existed
  end
end

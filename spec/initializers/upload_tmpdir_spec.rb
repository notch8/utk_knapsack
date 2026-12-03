# frozen_string_literal: true

require 'rails_helper'
require 'puma'
require 'puma/server'

RSpec.describe 'config/initializers/upload_tmpdir.rb' do
  let(:initializer) { HykuKnapsack::Engine.root.join('config', 'initializers', 'upload_tmpdir.rb') }
  let(:upload_tmpdir) { Dir.mktmpdir }

  before do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:fetch).and_call_original
  end

  after do
    Puma::Client.send(:remove_const, :Tempfile) if Puma::Client.const_defined?(:Tempfile, false)
    FileUtils.rm_rf(upload_tmpdir)
  end

  context 'when UPLOAD_TMPDIR is unset' do
    before { allow(ENV).to receive(:[]).with('UPLOAD_TMPDIR').and_return(nil) }

    it 'leaves Puma buffering request bodies in Dir.tmpdir' do
      load initializer

      expect(Puma::Client.const_defined?(:Tempfile, false)).to be false
    end
  end

  context 'when UPLOAD_TMPDIR is set' do
    before do
      allow(ENV).to receive(:[]).with('UPLOAD_TMPDIR').and_return(upload_tmpdir)
      allow(ENV).to receive(:fetch).with('UPLOAD_TMPDIR').and_return(upload_tmpdir)
      allow(Rails.application.config.middleware).to receive(:insert_before)
    end

    it 'buffers Puma request bodies there' do
      load initializer
      reader, writer = IO.pipe
      client = Puma::Client.new(reader)
      client.instance_variable_set(:@env, {})
      client.send(:setup_chunked_body, '')

      expect(File.dirname(client.body.path)).to eq upload_tmpdir
    ensure
      client&.body&.close
      [reader, writer].compact.each(&:close)
    end

    it 'writes multipart file parts there' do
      load initializer
      env = Rack::MockRequest.env_for(
        '/',
        method: 'POST',
        params: { file: Rack::Multipart::UploadedFile.new(io: StringIO.new('data'), filename: 'a.txt', content_type: 'text/plain') }
      )
      HykuKnapsack::UploadTmpdir::Middleware.new(->(e) { [200, {}, [Rack::Request.new(e).POST['file'][:tempfile].path]] }).call(env) => [_, _, [path]]

      expect(File.dirname(path)).to eq upload_tmpdir
      expect(File.extname(path)).to eq '.txt'
    end

    it 'adds the middleware at the top of the stack' do
      load initializer

      expect(Rails.application.config.middleware).to have_received(:insert_before).with(0, HykuKnapsack::UploadTmpdir::Middleware)
    end

    it 'removes files older than a day' do
      stale = File.join(upload_tmpdir, '.nfs0001')
      fresh = File.join(upload_tmpdir, 'puma20261203-1-abc')
      FileUtils.touch(stale, mtime: 2.days.ago.to_time)
      FileUtils.touch(fresh)
      load initializer

      expect(File.exist?(stale)).to be false
      expect(File.exist?(fresh)).to be true
    end
  end
end

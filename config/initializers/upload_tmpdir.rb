# frozen_string_literal: true

require 'tempfile'

if ENV['UPLOAD_TMPDIR'].present?
  module HykuKnapsack
    # Keeps request uploads, which can be several GB each, off the size-capped /tmp volume.
    module UploadTmpdir
      def self.dir
        ENV.fetch('UPLOAD_TMPDIR')
      end

      # Removes files left behind by pods killed mid-request.
      def self.sweep(older_than: 1.day.ago)
        Dir.children(dir).each do |name|
          path = File.join(dir, name)
          FileUtils.rm_f(path) if File.file?(path) && File.mtime(path) < older_than
        rescue Errno::ENOENT
          next
        end
      end

      # OVERRIDE Puma 7.2.1 Puma::Client#setup_body, #setup_chunked_body: buffers request bodies in UPLOAD_TMPDIR.
      #   Keep: Puma has no setting for its buffer directory.
      module PumaTempfile
        def self.create(basename, *_tmpdir, **options, &block)
          ::Tempfile.create(basename, UploadTmpdir.dir, **options, &block)
        end
      end

      # OVERRIDE Rack 2.2.23 Rack::Multipart::Parser::TEMPFILE_FACTORY: writes multipart file parts to UPLOAD_TMPDIR.
      #   Keep: Rack reads the factory per request from rack.multipart.tempfile_factory.
      MULTIPART_TEMPFILE_FACTORY = lambda do |filename, _content_type|
        ::Tempfile.new(['RackMultipart', ::File.extname(filename.gsub("\0", '%00'))[0, 129]], UploadTmpdir.dir)
      end

      class Middleware
        def initialize(app)
          @app = app
        end

        def call(env)
          env[Rack::RACK_MULTIPART_TEMPFILE_FACTORY] ||= MULTIPART_TEMPFILE_FACTORY
          @app.call(env)
        end
      end
    end
  end

  FileUtils.mkdir_p(HykuKnapsack::UploadTmpdir.dir, mode: 0o700)
  HykuKnapsack::UploadTmpdir.sweep

  require 'puma'
  require 'puma/server'
  # Puma::Client calls `Tempfile.create`, which resolves to this constant before ::Tempfile.
  Puma::Client.const_set(:Tempfile, HykuKnapsack::UploadTmpdir::PumaTempfile) unless Puma::Client.const_defined?(:Tempfile, false)

  Rails.application.config.middleware.insert_before 0, HykuKnapsack::UploadTmpdir::Middleware
end

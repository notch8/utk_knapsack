# frozen_string_literal: true

require 'tmpdir'

system_tmp = File.stat('/tmp') if File.directory?('/tmp')

if ENV['TMPDIR'].blank? && system_tmp&.world_writable? && !system_tmp.sticky?
  app_tmp = '/tmp/app'
  FileUtils.mkdir_p(app_tmp, mode: 0o700)
  ENV['TMPDIR'] = app_tmp
  MiniMagick.tmpdir = app_tmp if defined?(MiniMagick)
end

#!/usr/bin/env ruby

require 'open3'
DIR = File.dirname(__FILE__)

def service_wait(address)
  run_command("#{DIR}/service-wait.sh #{address}")
end

def run_command(command)
  stdout, stderr, status = Open3.capture3(command)
  raise stderr unless status.success?
  puts stdout
  stdout
end

def truthy?(value)
  !['', '0', 'f', 'false', 'off'].include?(value.to_s.downcase)
end

def migrations_list(query)
  result = run_command(query)
  result.split("\n").map(&:strip).reject(&:empty?)
rescue
  []
end

# Hyku's and the knapsack's only: gem engine migrations are copied into db/migrate under new
# versions, so their original versions never reach schema_migrations.
def app_migrations
  (Dir.glob('db/migrate/*.rb') + Dir.glob('../db/migrate/*.rb')).map do |migration_path|
    File.basename(migration_path).split('_').first
  end
end

begin
  db_host = ENV['DB_HOST']
  db_port = ENV['DB_PORT']
  fcrepo_host = ENV['FCREPO_HOST']
  fcrepo_port = ENV['FCREPO_PORT']
  solr_host = ENV['SOLR_HOST']
  solr_port = ENV['SOLR_PORT']
  db_user = ENV['DB_USER']
  db_name = ENV['DB_NAME']
  db_password = ENV['DB_PASSWORD']

  disable_wings = truthy?(ENV['HYRAX_SKIP_WINGS'])
  fcrepo_reachable = !disable_wings && fcrepo_host && fcrepo_host != 'NO_FCREPO_HOST_DEFINED'

  service_wait("#{db_host}:#{db_port}")
  service_wait("#{fcrepo_host}:#{fcrepo_port}") if fcrepo_reachable
  service_wait("#{solr_host}:#{solr_port}")

  migrations_run_query = "PGPASSWORD=#{db_password} psql -h #{db_host} -U #{db_user} #{db_name} -t -c \"SELECT version FROM schema_migrations ORDER BY schema_migrations\""
  migrations_run = migrations_list(migrations_run_query)

  migrations_fs = app_migrations

  if (migrations_fs - migrations_run).size > 0
    run_command('bundle exec rails db:create')
    run_command('bundle exec rails db:migrate')
    run_command('bundle exec rails db:seed')
  end
rescue => e
  puts "An error occurred: #{e.message}"
  exit 1
end

puts 'all migrations have been run'

# frozen_string_literal: true

# OVERRIDE Hyrax 5.3.0 config/initializers/1_healthz.rb: adds a Redis check, so /healthz/all fails when Redis is down.
#   Remove once samvera/hyku#3645 is released.
OkComputer::Registry.register 'redis',
                              OkComputer::RedisCheck.new(Rails.application.config_for(:redis).merge(timeout: 2))

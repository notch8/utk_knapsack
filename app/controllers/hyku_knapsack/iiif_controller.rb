# frozen_string_literal: true

module HykuKnapsack
  # Inherits ::ApplicationController (not HykuKnapsack::ApplicationController, a blank
  # ActionController::Base shell) for current_ability and the tenant auth_if_needed gate.
  class IiifController < ::ApplicationController
    PARAMETER = /(?!\.)(?:[\w.,:!^-]|%(?:21|2C|3A|5E))+/

    # <file set id>/<file id>, plus /v-<timestamp> if versioned, then info.json or the four IIIF parameters.
    # Keep in sync with the iiif_auth_fileset_id map in ops/shared-deploy.tmpl.yaml.
    IMAGE_REQUEST = %r{\A/iiif/2/(?<file_set_id>[\w-]+)(?:%2F|/)[\w-]+(?:(?:%2F|/)v-\d+)?/
                       (?:info\.json|#{PARAMETER}/#{PARAMETER}/#{PARAMETER}/#{PARAMETER})(?:\?.*)?\z}ix

    def show
      allowed = file_set_id && HykuKnapsack::IiifAuthorizationService.new(self).can?(:show, file_set_id)
      head(allowed ? :ok : :unauthorized)
    rescue Blacklight::Exceptions::RecordNotFound
      head :unauthorized
    end

    private

    def file_set_id
      uri = request.headers['X-Origin-URI'].to_s
      match = IMAGE_REQUEST.match(uri)
      Rails.logger.warn("Not a IIIF image request: #{uri.inspect}") unless match
      match&.[](:file_set_id)
    end
  end
end

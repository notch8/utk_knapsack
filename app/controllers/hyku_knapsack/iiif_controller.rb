# frozen_string_literal: true

module HykuKnapsack
  # Inherits ::ApplicationController (not HykuKnapsack::ApplicationController, a blank
  # ActionController::Base shell) for current_ability and the tenant auth_if_needed gate.
  class IiifController < ::ApplicationController
    ID = /\A[\w-]+\z/
    IMAGE_PART = /\A[\w,:!^-][\w.,:!^-]*\z/ # can't start with a dot

    def show
      uri = request.headers['X-Origin-URI'].to_s
      file_set_id = file_set_id_for(uri)
      Rails.logger.warn("Not a IIIF image request: #{uri.inspect}") unless file_set_id
      allowed = file_set_id && HykuKnapsack::IiifAuthorizationService.new(self).can?(:show, file_set_id)
      head(allowed ? :ok : :unauthorized)
    rescue Blacklight::Exceptions::RecordNotFound
      head :unauthorized
    end

    private

    # /iiif/2/<file set>/<file>/ then info.json or <region>/<size>/<rotation>/<quality.format>.
    # Must accept every URL the nginx iiif_auth_fileset_id map does, or one refusal is cached for the whole file set.
    def file_set_id_for(uri)
      path = CGI.unescape(uri.split('?').first.to_s)
      root, iiif, version, file_set, file, *image = path.split('/', -1)
      return unless [root, iiif, version] == ['', 'iiif', '2'] && [file_set, file].all?(ID)

      file_set if [1, 4].include?(image.size) && image.all?(IMAGE_PART)
    end
  end
end

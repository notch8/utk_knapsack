# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'IIIF access checks', type: :request, clean: true, multitenant: true do
  let(:account) { create(:account) }
  let(:tile) { '0,0,512,512/512,/0/default.jpg' }
  let(:read_groups) { ['public'] }
  let(:file_set) { FactoryBot.valkyrie_create(:hyrax_file_set, read_groups:) }

  before do
    WebMock.disable!
    Apartment::Tenant.create(account.tenant)
    Apartment::Tenant.switch(account.tenant) do
      Site.update(account:)
      # Hyku drops grants to groups the tenant doesn't have.
      RolesService.create_default_hyrax_groups_with_roles!
      file_set
    end
  end

  after do
    WebMock.enable!
    Apartment::Tenant.drop(account.tenant)
  end

  def check(uri)
    get "http://#{account.cname}/check-iiif", headers: { 'X-Origin-URI' => uri }
    response.status
  end

  # Whether nginx reuses one cached decision for this URL and the rest of its file set.
  def shared_by_nginx?(uri)
    template = HykuKnapsack::Engine.root.join('ops', 'shared-deploy.tmpl.yaml').read
    pattern = template[/iiif_auth_fileset_id \{\s+"~([^"]+)"/, 1]
    Regexp.new(pattern.gsub('${DOLLAR}', '$')).match?(uri)
  end

  context 'with a public file set' do
    it 'allows tiles and info.json, with encoded or plain slashes', :aggregate_failures do
      ['%2F', '%2f', '/'].product([tile, 'info.json', 'full/max/!90/native.tif', 'junk/x/0/y.z']).each do |slash, request|
        uri = "/iiif/2/#{file_set.id}#{slash}file-1/#{request}"
        expect(check(uri)).to eq(200), uri.inspect
        expect(shared_by_nginx?(uri)).to be(true), uri.inspect
      end
    end

    it 'allows encoded punctuation and query strings, which nginx does not share', :aggregate_failures do
      ['0%2C0%2C512%2C512/512%2C/0/default.jpg', '0%2c0%2c512%2c512/512%2c/0/default.jpg', "#{tile}?x=1"].each do |request|
        uri = "/iiif/2/#{file_set.id}%2Ffile-1/#{request}"
        expect(check(uri)).to eq(200), uri.inspect
        expect(shared_by_nginx?(uri)).to be(false), uri.inspect
      end
    end

    it 'denies anything but a well-formed image request', :aggregate_failures do
      ["/iiif/2/#{file_set.id}/file-1/../../other/file/#{tile}",
       "/iiif/2/#{file_set.id}/../other/file/#{tile}",
       "/iiif/2/#{file_set.id}/%2e%2e/other/file/#{tile}",
       "/iiif/2/#{file_set.id}%2F..%2Fother%2Ffile/#{tile}",
       "/iiif/2/#{file_set.id}%252Ffile-1/#{tile}",
       "/iiif/2/#{file_set.id}/#{tile}",
       "/iiif/3/#{file_set.id}%2Ffile-1/#{tile}",
       "/iiif/2/#{file_set.id}%2Ffile-1/../other/0/default.jpg",
       "/iiif/2/#{file_set.id}%2Ffile-1/v-1/#{tile}",
       ''].each do |uri|
        expect(check(uri)).to eq(401), uri.inspect
        expect(shared_by_nginx?(uri)).to be(false), uri.inspect
      end
    end
  end

  it 'logs a request it cannot parse' do
    allow(Rails.logger).to receive(:warn)
    check('/iiif/2/nope')
    expect(Rails.logger).to have_received(:warn).with('Not a IIIF image request: "/iiif/2/nope"').once
  end

  it 'denies a file set that does not exist' do
    expect(check("/iiif/2/missing%2Ffile-1/#{tile}")).to eq 401
  end

  context 'with an institution-only file set' do
    let(:read_groups) { ['registered'] }

    it 'allows signed-in users only' do
      expect(check("/iiif/2/#{file_set.id}%2Ffile-1/#{tile}")).to eq 401
      attributes = attributes_for(:user).slice(:email, :password)
      post "http://#{account.cname}/users", params: { user: attributes.merge(password_confirmation: attributes[:password]) }
      login_as User.last
      expect(check("/iiif/2/#{file_set.id}%2Ffile-1/#{tile}")).to eq 200
    end
  end

  context 'with a private file set' do
    let(:read_groups) { [] }

    it 'denies visitors' do
      expect(check("/iiif/2/#{file_set.id}%2Ffile-1/#{tile}")).to eq 401
    end
  end
end

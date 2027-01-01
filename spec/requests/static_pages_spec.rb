# typed: false
# frozen_string_literal: true

require "spec_helper"

# Renders the pages that spec/integration/hardcoded_domain_spec.rb skips because they mention
# morph.io on purpose. A controller spec without render_views passes even if the page can't render.
describe "Static pages", type: :request do
  include Devise::Test::IntegrationHelpers

  documentation_paths = Rails.application.routes.routes
                             .select { |route| route.verb == "GET" }
                             .map { |route| route.path.spec.to_s.delete_suffix("(.:format)") }
                             .select { |path| path.start_with?("/documentation") }
                             .uniq

  it "renders the home page when signed out" do
    get "/"
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Get started")
  end

  it "renders the home page when signed in" do
    sign_in create(:user)
    get "/"
    expect(response).to have_http_status(:ok)
  end

  it "renders the markdown on the documentation index as HTML" do
    get "/documentation"
    expect(response.body).to include("<li>max 24 hours run time for a single run</li>")
  end

  documentation_paths.each do |path|
    it "renders #{path}" do
      create(:scraper) # /documentation/api uses the first scraper as its example
      get path
      follow_redirect! while response.redirect?
      expect(response).to have_http_status(:ok)
    end
  end
end

# typed: false
# frozen_string_literal: true

require "spec_helper"

# rubocop:disable RSpec/DescribeClass
describe "config/initializers/searchkick.rb" do
  subject(:client_options) { Searchkick.client_options }

  let(:api_versioning) { "true" }
  let(:existing_options) { {} }
  let(:vendor_json) { "application/vnd.elasticsearch+json; compatible-with=7" }

  around do |example|
    original_options = Searchkick.client_options
    original_env = ENV.fetch("ELASTIC_CLIENT_APIVERSIONING", nil)
    example.run
  ensure
    Searchkick.client_options = original_options
    Searchkick.client = nil
    ENV["ELASTIC_CLIENT_APIVERSIONING"] = original_env
  end

  before do
    ENV["ELASTIC_CLIENT_APIVERSIONING"] = api_versioning
    Searchkick.client_options = existing_options
    # Searchkick keeps its client, so drop it to get one built with these options
    Searchkick.client = nil
    load Rails.root.join("config/initializers/searchkick.rb")
  end

  %w[true 1].each do |value|
    context "when API versioning is #{value.inspect}" do
      let(:api_versioning) { value }

      it "sets the vendor Content-Type" do
        expect(client_options).to eq(transport_options: { headers: { content_type: vendor_json } })
      end
    end
  end

  [nil, "false", "test"].each do |value|
    context "when API versioning is #{value.inspect}" do
      let(:api_versioning) { value }

      it "leaves the client options alone" do
        expect(client_options).to eq({})
      end
    end
  end

  context "when client options are already set" do
    let(:existing_options) { { retry_on_failure: 5, transport_options: { request: { timeout: 9 } } } }

    it "adds the Content-Type to them" do
      expect(client_options).to eq(
        retry_on_failure: 5,
        transport_options: { request: { timeout: 9 }, headers: { content_type: vendor_json } }
      )
    end
  end

  # Elasticsearch 8 rejects a request unless these two headers match
  context "when a request is sent", :webmock do
    before do
      # The client checks that it is talking to Elasticsearch before its first request
      stub_request(:any, /.*/).to_return(
        body: { version: { number: "8.19.24" }, tagline: "You Know, for Search" }.to_json,
        headers: { "Content-Type" => "application/json", "X-Elastic-Product" => "Elasticsearch" }
      )
      Searchkick.client.search(index: "scrapers", body: { query: { match_all: {} } })
    end

    it "sends matching vendor headers" do
      expect(a_request(:post, %r{/scrapers/_search})
        .with(headers: { "Accept" => vendor_json, "Content-Type" => vendor_json })).to have_been_made
    end
  end
end
# rubocop:enable RSpec/DescribeClass

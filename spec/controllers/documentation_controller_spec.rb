# typed: false
# frozen_string_literal: true

require "spec_helper"

RSpec.describe DocumentationController, type: :controller do
  describe "GET #api" do
    let(:scraper) { create(:scraper, full_name: "test/example-scraper") }
    let(:default_scraper) { create(:scraper, full_name: "mlandauer/scraper-blue-mountains") }

    context "with no scraper parameter" do
      before { default_scraper }

      it "returns http success" do
        get :api
        expect(response).to have_http_status(:success)
      end

      it "uses the default scraper" do
        get :api
        expect(assigns(:scraper)).to eq(default_scraper)
      end

      it "sets the query from the scraper database" do
        # rubocop:disable RSpec/VerifiedDoubles
        # Using unverified double for Database because it's a dynamic object
        # that doesn't have a fixed class interface we can verify against
        database = double(select_first_ten: "SELECT * FROM data LIMIT 10")
        # rubocop:enable RSpec/VerifiedDoubles
        # rubocop:disable RSpec/AnyInstance
        # Using allow_any_instance_of here because the controller instantiates Scraper
        # internally and we need to stub the database method for testing the query assignment
        allow_any_instance_of(Scraper).to receive(:database).and_return(database)
        # rubocop:enable RSpec/AnyInstance
        get :api
        expect(assigns(:query)).to eq("SELECT * FROM data LIMIT 10")
      end
    end

    context "with scraper parameter" do
      before { scraper }

      it "returns http success" do
        get :api, params: { scraper: "test/example-scraper" }
        expect(response).to have_http_status(:success)
      end

      it "finds the specified scraper" do
        get :api, params: { scraper: "test/example-scraper" }
        expect(assigns(:scraper)).to eq(scraper)
      end

      it "sets the query from the specified scraper" do
        # rubocop:disable RSpec/VerifiedDoubles
        # Using unverified double for Database because it's a dynamic object
        # that doesn't have a fixed class interface we can verify against
        database = double(select_first_ten: "SELECT * FROM custom LIMIT 10")
        # rubocop:enable RSpec/VerifiedDoubles
        # rubocop:disable RSpec/AnyInstance
        # Using allow_any_instance_of here because the controller instantiates Scraper
        # internally and we need to stub the database method for testing the query assignment
        allow_any_instance_of(Scraper).to receive(:database).and_return(database)
        # rubocop:enable RSpec/AnyInstance
        get :api, params: { scraper: "test/example-scraper" }
        expect(assigns(:query)).to eq("SELECT * FROM custom LIMIT 10")
      end
    end

    context "when specified scraper not found and no default exists" do
      it "falls back to first scraper" do
        first_scraper = create(:scraper)
        get :api, params: { scraper: "nonexistent/scraper" }
        expect(assigns(:scraper)).to eq(first_scraper)
      end
    end

    describe "scraper status API section" do
      render_views

      before { default_scraper }

      it "is shown to admins" do
        sign_in create(:user, admin: true)
        get :api
        expect(response.body).to include("Scraper status API (admins only)")
        expect(response.body).to include("/api/owners/[owner]/scrapers")
        expect(response.body).to include("/api/scrapers/mlandauer/scraper-blue-mountains?last_log_lines=20")
      end

      it "is hidden from people who aren't admins" do
        sign_in create(:user)
        get :api
        expect(response.body).not_to include("Scraper status API")
      end

      it "is hidden when signed out" do
        get :api
        expect(response.body).not_to include("Scraper status API")
      end
    end

    context "with maximal scraper data" do
      let(:maximal_scraper) { create(:scraper, :maximal) }

      before { maximal_scraper }

      it "handles maximal scraper data" do
        get :api, params: { scraper: maximal_scraper.full_name }
        expect(response).to have_http_status(:success)
        expect(assigns(:scraper)).to eq(maximal_scraper)
      end
    end
  end
end

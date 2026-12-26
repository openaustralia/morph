# typed: false
# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Scraper status API", type: :request do
  let(:admin) { create(:user, admin: true) }
  let(:owner) { create(:user) }
  let!(:scraper) { create(:scraper, owner: owner, name: "alpha", auto_run: true) }
  let!(:private_scraper) { create(:scraper, owner: owner, name: "hidden", private: true) }

  def get_json(path, key: admin.api_key, params: {})
    get path, params: params, headers: key ? { "X-API-KEY" => key } : {}
    response.parsed_body
  end

  shared_examples "an admin-only endpoint" do |path_method|
    let(:path) { send(path_method) }

    it "rejects a missing key" do
      expect(get_json(path, key: nil)).to eq("error" => "API key is missing")
      expect(response).to have_http_status(:unauthorized)
    end

    it "rejects a blank key" do
      get_json(path, key: nil, params: { key: "" })
      expect(response).to have_http_status(:unauthorized)
    end

    it "rejects an invalid key" do
      expect(get_json(path, key: "not-a-key")).to eq("error" => "API key is not valid")
      expect(response).to have_http_status(:unauthorized)
    end

    it "forbids a non-admin key" do
      expect(get_json(path, key: create(:user).api_key)).to eq("error" => "API key does not belong to an admin")
      expect(response).to have_http_status(:forbidden)
    end

    it "accepts an admin key as the key param" do
      get_json(path, key: nil, params: { key: admin.api_key })
      expect(response).to have_http_status(:ok)
    end

    it "does not set a session cookie" do
      get_json(path)
      expect(response.headers["Set-Cookie"]).to be_nil
    end
  end

  it "keeps the key param out of the logs" do
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    expect(filter.filter("key" => "secret", "keyword" => "kept")).to eq("key" => "[FILTERED]", "keyword" => "kept")
  end

  describe "GET /api/owners/:owner/scrapers" do
    def list_path
      "/api/owners/#{owner.nickname}/scrapers"
    end

    it_behaves_like "an admin-only endpoint", :list_path

    it "lists the owner's readable scrapers with their last run" do
      create(:run, scraper: scraper, queued_at: 2.days.ago, finished_at: 2.days.ago, status_code: 0)
      latest = create(:run, scraper: scraper, queued_at: 1.hour.ago, started_at: 1.hour.ago,
                            finished_at: 30.minutes.ago, status_code: 255, git_revision: "abc123")

      json = get_json(list_path)

      expect(json).to include("scraper_count" => 1, "page_count" => 1)
      expect(json["scrapers"].pluck("full_name")).to eq [scraper.full_name]
      listed = json["scrapers"].first
      expect(listed).to include("owner" => owner.nickname, "private" => false, "auto_run" => true,
                                "running" => false, "requires_attention" => true)
      expect(listed["last_run"]).to include("id" => latest.id, "state" => "finished", "succeeded" => false,
                                            "status_code" => 255, "git_revision" => "abc123")
    end

    it "picks the newer of two runs queued in the same second" do
      queued_at = Time.zone.now.change(usec: 0)
      create(:run, scraper: scraper, queued_at: queued_at)
      newer = create(:run, scraper: scraper, queued_at: queued_at)

      expect(get_json(list_path)["scrapers"].first["last_run"]).to include("id" => newer.id)
    end

    it "includes private scrapers the key's owner collaborates on" do
      create(:collaboration, scraper: private_scraper, owner: admin, pull: true)

      expect(get_json(list_path)["scrapers"].pluck("name")).to eq %w[alpha hidden]
    end

    it "does not repeat a scraper that has several collaborators" do
      create(:collaboration, scraper: scraper, owner: admin, pull: true)
      create(:collaboration, scraper: scraper, owner: create(:user), pull: true)

      expect(get_json(list_path)).to include("scraper_count" => 1)
    end

    it "pages with count" do
      create(:scraper, owner: owner, name: "beta")

      json = get_json(list_path, params: { count: 1, page: 2 })

      expect(json).to include("scraper_count" => 2, "page_count" => 2)
      expect(json["scrapers"].pluck("name")).to eq ["beta"]
    end

    it "returns 404 for an unknown owner" do
      expect(get_json("/api/owners/nobody-here/scrapers")).to eq("error" => "not found")
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "GET /api/scrapers/:owner/:name" do
    def show_path
      "/api/scrapers/#{scraper.full_name}"
    end

    it_behaves_like "an admin-only endpoint", :show_path

    it "returns 404 for a private scraper the key cannot read" do
      expect(get_json("/api/scrapers/#{private_scraper.full_name}")).to eq("error" => "not found")
      expect(response).to have_http_status(:not_found)
    end

    it "returns 404 for an unknown scraper" do
      get_json("/api/scrapers/#{owner.nickname}/missing")
      expect(response).to have_http_status(:not_found)
    end

    it "gives null runs for a scraper that has never run" do
      expect(get_json(show_path)).to include("last_run" => nil, "last_finished_run" => nil)
    end

    it "shows the last finished run, extras and no tables or log by default" do
      finished = create(:run, scraper: scraper, queued_at: 2.hours.ago, finished_at: 1.hour.ago, status_code: 0)
      create(:run, scraper: scraper, queued_at: 1.minute.ago)

      json = get_json(show_path)

      expect(json["last_run"]).to include("state" => "queued", "succeeded" => nil)
      expect(json["last_finished_run"]).to include("id" => finished.id, "succeeded" => true)
      expect(json["tables"]).to eq []
      expect(json).to include("sqlite_db_size", "memory_mb", "created_at")
      expect(json).not_to have_key("last_log_lines")
    end

    context "with a scraper database" do
      before do
        FileUtils.mkdir_p(scraper.data_path)
        SQLite3::Database.new(scraper.database.sqlite_db_path) do |db|
          db.execute("CREATE TABLE data (council_reference TEXT, authority_label TEXT)")
        end
      end

      after { FileUtils.rm_rf(scraper.data_path) }

      it "lists tables and their columns" do
        expect(get_json(show_path)["tables"])
          .to eq [{ "name" => "data", "columns" => %w[council_reference authority_label] }]
      end
    end

    context "with log lines" do
      before do
        run = create(:run, scraper: scraper, queued_at: 1.hour.ago, finished_at: 1.minute.ago, status_code: 1)
        5.times { |i| run.log_lines.create!(stream: i.even? ? "stdout" : "stderr", text: "line #{i}") }
        run.log_lines.create!(stream: "internalerr", text: "morph error")
      end

      it "returns the last N lines from every stream, oldest first" do
        json = get_json(show_path, params: { last_log_lines: 2 })
        expect(json["last_log_lines"].pluck("text")).to eq ["line 4", "morph error"]
      end

      it "filters by stream" do
        json = get_json(show_path, params: { last_log_lines: 10, streams: "stderr" })
        expect(json["last_log_lines"].pluck("text")).to eq ["line 1", "line 3"]
      end

      it "ignores a value that is not a positive whole number" do
        expect(get_json(show_path, params: { last_log_lines: "-3" })).not_to have_key("last_log_lines")
      end

      it "caps the number of lines" do
        stub_const("Api::ScrapersController::MAX_LOG_LINES", 3)
        expect(get_json(show_path, params: { last_log_lines: 1000 })["last_log_lines"].size).to eq 3
      end
    end
  end
end

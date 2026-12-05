# typed: false
# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

describe Morph::MysqlMigration::TextScrub do
  subject(:text_scrub) { described_class.new(client, progress_path: progress_path, batch_rows: batch_rows) }

  let(:client) { ActiveRecord::Base.connection.raw_connection }
  let(:dir) { Dir.mktmpdir }
  let(:progress_path) { File.join(dir, "scrub-progress.json") }
  let(:batch_rows) { 2 }

  before { allow($stdout).to receive(:puts) }

  after { FileUtils.remove_entry(dir) }

  def insert_comment(body)
    client.query("INSERT INTO active_admin_comments (namespace, body, resource_id, resource_type) VALUES ('admin', #{body.nil? ? 'NULL' : "'#{body}'"}, '1', 'Scraper')")
  end

  def log_texts
    LogLine.order(:id).pluck(:text)
  end

  describe "#run!" do
    it "replaces each free-text and profile column with fixed text, and owner nicknames with distinct ones" do
      owners = [create(:user, name: "Real Person", nickname: "realperson", blog: "https://real.example.com", company: "Real Co", gravatar_url: "https://gravatar.com/real"),
                create(:user, name: "Other Person", nickname: "otherperson", blog: "https://other.example.com", company: "Other Co", gravatar_url: "https://gravatar.com/other")]
      create(:log_line, text: "secret token abc123")
      client.query("INSERT INTO api_queries (query, created_at, updated_at) VALUES ('select * from data where email = ''a@b.c''', NOW(), NOW())")
      client.query("INSERT INTO domains (name, meta, title, created_at, updated_at) VALUES ('example.com', 'a real description', 'a real title', NOW(), NOW())")
      insert_comment("a real comment")

      text_scrub.run!

      expect(log_texts).to eq ["Log output removed for rehearsal"]
      expect(client.query("SELECT query FROM api_queries", as: :array).first).to eq ["Query removed for rehearsal"]
      expect(client.query("SELECT meta, title FROM domains", as: :array).first).to eq ["Description removed for rehearsal", "Title removed for rehearsal"]
      expect(client.query("SELECT body FROM active_admin_comments", as: :array).first).to eq ["Comment removed for rehearsal"]
      expect(owners.map { |o| o.reload.attributes.slice("name", "blog", "company", "gravatar_url").values }.uniq)
        .to eq [["Scrubbed owner", "https://example.invalid/", "Scrubbed company", "https://example.invalid/gravatar.png"]]
      expect(owners.map { |o| o.reload.nickname }).to eq(owners.map { |o| "owner-#{o.id}" })
    end

    it "leaves empty values empty" do
      create(:log_line, text: nil)
      create(:log_line, text: "")
      owner = create(:user, name: nil, company: "", blog: nil)

      text_scrub.run!

      expect(log_texts).to eq [nil, ""]
      expect(owner.reload).to have_attributes(name: nil, company: "", blog: nil)
    end

    it "works through a table in batches and removes its progress file when finished" do
      run = create(:run)
      5.times { create(:log_line, run: run, text: "real") }

      result = text_scrub.run!

      expect(log_texts).to all(eq("Log output removed for rehearsal"))
      expect(result).to include("log_lines" => 5)
      expect(File.exist?(progress_path)).to be false
      expect(text_scrub.timings).to include("log_lines" => be_a(Numeric))
    end

    it "carries on from the last finished batch after an interruption" do
      run = create(:run)
      5.times { create(:log_line, run: run, text: "real") }
      updates = 0
      allow(client).to receive(:query).and_wrap_original do |original, sql, *args, **kwargs|
        updates += 1 if sql.start_with?("UPDATE `log_lines`")
        raise "connection lost" if updates == 2 && sql.start_with?("UPDATE `log_lines`")

        original.call(sql, *args, **kwargs)
      end

      expect { text_scrub.run! }.to raise_error("connection lost")
      finished = JSON.parse(File.read(progress_path)).fetch("log_lines")
      expect(finished).to be_positive
      expect(LogLine.where(id: ..finished).pluck(:text)).to all(eq("Log output removed for rehearsal"))

      updates = -100
      text_scrub.run!

      expect(log_texts).to all(eq("Log output removed for rehearsal"))
    end

    it "trusts its progress file, and the check afterwards catches a stale one" do
      run = create(:run)
      lines = Array.new(3) { create(:log_line, run: run, text: "real") }
      File.write(progress_path, JSON.generate("log_lines" => lines.first.id))

      text_scrub.run!
      File.write(progress_path, "{}") # run! removed it, as it does when finished

      expect(lines.first.reload.text).to eq "real"
      expect(text_scrub.remaining_real_values).to include(a_string_matching(/log_lines.text still holds real values from id/))
    end
  end

  describe "#remaining_real_values" do
    it "is empty for an empty database and after a scrub" do
      create(:log_line, text: "real")

      expect(text_scrub.remaining_real_values).not_to be_empty

      text_scrub.run!

      expect(text_scrub.remaining_real_values).to be_empty
    end

    it "names each column that still holds real values" do
      create(:user, name: "Real Person", company: "Real Co")

      expect(text_scrub.remaining_real_values).to include(
        a_string_matching(/owners.name /), a_string_matching(/owners.nickname /), a_string_matching(/owners.company /)
      )
    end
  end

  describe "the column list" do
    let(:schema) { ActiveRecord::Base.connection }

    it "only names columns that exist in db/schema.rb" do
      missing = Morph::MysqlMigration::Scrub::COVERED_COLUMNS.flat_map do |table, columns|
        next ["#{table} (no such table)"] unless schema.table_exists?(table)

        columns.reject { |c| schema.column_exists?(table, c) }.map { |c| "#{table}.#{c}" }
      end

      expect(missing).to be_empty
    end

    it "uses placeholders that fit their column, so no length or NOT NULL constraint is broken" do
      described_class::COLUMNS.each do |table, columns|
        columns.each do |column, replacement|
          limit = schema.columns(table).find { |c| c.name == column }.limit
          longest = client.query("SELECT MAX(CHAR_LENGTH(#{replacement})) FROM (SELECT 99999999 AS id) AS t", as: :array).first.first
          expect(longest).to be <= limit if limit
          expect(replacement).not_to include("NULL")
        end
      end
    end
  end
end

# typed: false
# frozen_string_literal: true

require "spec_helper"
require_relative "../../../lib/tasks/support/db_backup_utils"

RSpec.describe DbBackupUtils do
  # mysqldump has its own connection, so it can't see records inside the transaction specs normally run in.
  # Only use this where the records matter, because it's slower and has to clean up after itself.
  shared_context "with records mysqldump can see" do
    self.use_transactional_tests = false

    let!(:first_person) { create(:user, nickname: "first-person") }
    let!(:second_person) { create(:user, nickname: "second-person") }

    after { Owner.where(id: [first_person.id, second_person.id]).delete_all }
  end

  describe "tool availability" do
    it "has mysqldump available (REQUIRED)" do
      expect(mysqldump_available?).to be(true), "mysqldump is required but not found in PATH"
    end

    it "checks for zstd availability" do
      require_zstd
      expect(zstd_available?).to be true
      # if zstd_available?
      #   expect(zstd_available?).to be true
      # else
      #   skip "zstd not installed - compression tests will be skipped"
      # end
    end
  end

  describe ".mysqldump_cmd" do
    it "restores MYSQL_PWD environment variable after block execution" do
      original_pwd = ENV.fetch("MYSQL_PWD", nil)

      described_class.mysqldump_cmd { |_cmd| nil }

      expect(ENV.fetch("MYSQL_PWD", nil)).to eq(original_pwd)
    end

    it "restores MYSQL_PWD even when block raises error" do
      original_pwd = ENV.fetch("MYSQL_PWD", nil)

      expect do
        described_class.mysqldump_cmd { raise "test error" }
      end.to raise_error("test error")

      expect(ENV.fetch("MYSQL_PWD", nil)).to eq(original_pwd)
    end
  end

  describe ".dump_compressed" do
    let(:output_file) { "tmp/test_dump_#{Time.now.to_i}.sql.zst" }
    let(:decompressed) { `zstd -dc #{output_file}` }

    before { require_zstd }

    after { FileUtils.rm_f(output_file) }

    it "creates a compressed dump of the table" do
      described_class.dump_compressed("--no-data", "owners", output_file)

      # The web container has MariaDB's mysqldump
      expect(decompressed).to match(/^-- (MySQL|MariaDB) dump/).and include("CREATE TABLE `owners`")
    end

    it "dumps every table in an array" do
      described_class.dump_compressed("--no-data", %w[owners scrapers], output_file)

      expect(decompressed).to include("CREATE TABLE `owners`", "CREATE TABLE `scrapers`")
    end

    it "adds to an existing file when append is true" do
      described_class.dump_compressed("--no-data", "owners", output_file)
      described_class.dump_compressed("--no-data", "scrapers", output_file, append: true)

      expect(decompressed).to include("CREATE TABLE `owners`", "CREATE TABLE `scrapers`")
    end

    it "aborts when mysqldump fails" do
      expect { described_class.dump_compressed("", "nonexistent_table", output_file) }
        .to raise_error(SystemExit).and output(/Failed to dump/).to_stderr
    end

    context "with saved records" do
      include_context "with records mysqldump can see"

      it "includes them" do
        described_class.dump_compressed("", "owners", output_file)

        expect(decompressed).to include("INSERT INTO", "first-person", "second-person")
      end
    end
  end

  describe ".dump_with_id_batches" do
    let(:output_file) { "tmp/test_batch_dump_#{Time.now.to_i}.sql" }
    let(:compressed_file) { "#{output_file}.zst" }
    let(:table) { "owners" }
    let(:column) { "id" }

    after do
      FileUtils.rm_f(output_file)
      FileUtils.rm_f(compressed_file)
    end

    context "without compression" do
      it "creates empty file for empty ids without append" do
        described_class.dump_with_id_batches(table, column, [], output_file, append: false)

        expect(File.exist?(output_file)).to be true
        expect(File.size(output_file)).to eq(0)
      end

      it "does nothing for empty ids with append" do
        described_class.dump_with_id_batches(table, column, [], output_file, append: true)

        expect(File.exist?(output_file)).to be false
      end

      it "creates the table once when the ids need several batches" do
        allow(described_class).to receive(:dump_batch).and_call_original

        # Too many for one batch, which is limited to 800 characters
        described_class.dump_with_id_batches(table, column, (1..300).to_a, output_file)

        expect(described_class).to have_received(:dump_batch).at_least(:twice)
        expect(File.read(output_file).scan("CREATE TABLE `owners`").count).to eq(1)
      end
    end

    context "with saved records" do
      include_context "with records mysqldump can see"

      it "dumps only the records with those ids" do
        described_class.dump_with_id_batches(table, column, [first_person.id], output_file)

        content = File.read(output_file)
        expect(content).to include("CREATE TABLE `owners`", "INSERT INTO", "first-person")
        expect(content).not_to include("second-person")
      end

      it "adds to an existing file when append is true" do
        described_class.dump_with_id_batches(table, column, [first_person.id], output_file)
        described_class.dump_with_id_batches(table, column, [second_person.id], output_file, append: true)

        expect(File.read(output_file)).to include("first-person", "second-person")
      end

      it "compresses the dump when compress is true" do
        require_zstd
        described_class.dump_with_id_batches(table, column, [first_person.id], compressed_file, compress: true)

        expect(`zstd -dc #{compressed_file}`).to include("CREATE TABLE `owners`", "first-person")
      end
    end
  end

  describe ".dump_batch" do
    let(:output_file) { "tmp/test_single_batch_#{Time.now.to_i}.sql" }
    let(:compressed_file) { "#{output_file}.zst" }
    let(:table) { "owners" }
    let(:column) { "id" }

    after do
      FileUtils.rm_f(output_file)
      FileUtils.rm_f(compressed_file)
    end

    it "does nothing for empty ids" do
      described_class.dump_batch(table, column, [], output_file, true, false)

      expect(File.exist?(output_file)).to be false
    end

    it "creates the table in the first batch" do
      described_class.dump_batch(table, column, [1], output_file, true, false)

      expect(File.read(output_file)).to include("DROP TABLE IF EXISTS `owners`", "CREATE TABLE `owners`")
    end

    context "with saved records" do
      include_context "with records mysqldump can see"

      it "adds only the records in later batches" do
        described_class.dump_batch(table, column, [first_person.id], output_file, true, false)
        described_class.dump_batch(table, column, [second_person.id], output_file, false, false)

        content = File.read(output_file)
        expect(content.scan("CREATE TABLE `owners`").count).to eq(1)
        expect(content).to include("first-person", "second-person")
      end

      it "compresses the dump when compress is true" do
        require_zstd
        described_class.dump_batch(table, column, [first_person.id], compressed_file, true, true)

        expect(`zstd -dc #{compressed_file}`).to include("first-person")
      end
    end

    it "aborts on mysqldump failure" do
      expect do
        described_class.dump_batch("nonexistent_table", column, [999], output_file, true, false)
      end.to raise_error(SystemExit)
    end
  end

  describe ".puts_help" do
    let(:backup_file) { "tmp/test_backup_for_help.sql.zst" }

    before do
      FileUtils.mkdir_p("tmp")
      File.write(backup_file, "x" * 1_048_576) # 1 MB
    end

    after do
      FileUtils.rm_f(backup_file)
    end

    it "displays backup file information" do
      expect { described_class.puts_help(backup_file) }
        .to output(/Created #{Regexp.escape(backup_file)}/).to_stdout
    end

    it "displays file size in human readable format" do
      expect { described_class.puts_help(backup_file) }
        .to output(/1(\.\d+)?\s*(MB|MiB)/i).to_stdout
    end

    it "displays restore instructions" do
      output = capture_stdout { described_class.puts_help(backup_file) }

      expect(output).to include("To restore this backup:")
      expect(output).to include("bundle exec rake db:drop db:create")
      expect(output).to include("zstd -dc #{backup_file}")
      expect(output).to include("bundle exec rails db -p")
    end

    it "handles small files" do
      small_file = "tmp/small_backup.sql.zst"
      File.write(small_file, "test")

      expect { described_class.puts_help(small_file) }
        .to output(/\d+\s*(B|bytes)/i).to_stdout

      FileUtils.rm_f(small_file)
    end
  end
end

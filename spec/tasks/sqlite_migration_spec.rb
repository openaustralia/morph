# typed: false
# frozen_string_literal: true

require "spec_helper"
require "rake"
require "tmpdir"

RSpec.describe "app:sqlite_migration", type: :integration do # rubocop:disable RSpec/DescribeClass
  let(:dir) { Dir.mktmpdir }
  let(:env) { {} }

  before do
    Rails.application.load_tasks if Rake::Task.tasks.empty?
    stub_const("ENV", ENV.to_h.merge(env))
  end

  after { FileUtils.remove_entry(dir) }

  def run_task(name)
    Rake::Task["app:sqlite_migration:#{name}"].reenable
    Rake::Task["app:sqlite_migration:#{name}"].invoke
  end

  # Runs a task that should stop early, and returns its exit status
  def exit_status(name)
    run_task(name)
  rescue SystemExit => e
    e.status
  end

  shared_context "with rsync mocked" do
    let(:log) { File.join(dir, "move.jsonl") }
    let(:env) do
      { "SQLITE_SOURCE" => "old.example.org:/x", "SQLITE_DESTINATION" => "/y", "BWLIMIT_KBPS" => "100",
        "MAX_DELETE" => "10", "LOG_FILE" => log }
    end
    let(:read_only) { true }
    let(:commands) { [] }

    before do
      SiteSetting.read_only_mode = read_only
      allow(Socket).to receive(:gethostname).and_return("morph2026")
      runner = lambda do |argv, on_line|
        commands << argv
        on_line.call("Number of files transferred: 3\n")
        0
      end
      stub_const("Morph::SqliteMigration::Sync::DEFAULT_RUNNER", runner)
    end
  end

  describe "bulk" do
    include_context "with rsync mocked"

    it "prints the result" do
      expect { run_task("bulk") }.to output(/Files copied:\s+3/).to_stdout
    end

    it "never deletes" do
      expect { run_task("bulk") }.to output.to_stdout
      expect(commands.flatten).not_to include("--delete")
    end

    it "adds a record to LOG_FILE" do
      expect { run_task("bulk") }.to output.to_stdout
      expect(JSON.parse(File.read(log))).to include("mode" => "bulk", "files_transferred" => 3)
    end

    context "without a speed limit" do
      let(:env) { super().merge("BWLIMIT_KBPS" => "") }

      it "stops and says why" do
        expect { exit_status("bulk") }.to output(/bulk copy failed: a speed limit is required/).to_stderr
      end
    end

    context "when the site is not read-only" do
      let(:read_only) { false }

      it "stops and says why" do
        expect { exit_status("bulk") }.to output(/not in read-only mode/).to_stderr
      end

      it "copies nothing" do
        expect { exit_status("bulk") }.to output.to_stderr
        expect(commands).to be_empty
      end
    end
  end

  describe "delta" do
    include_context "with rsync mocked"

    it "deletes, up to MAX_DELETE" do
      expect { run_task("delta") }.to output.to_stdout
      expect(commands.flatten).to include("--delete", "--max-delete=10")
    end
  end

  describe "manifest" do
    let(:env) { { "DIR" => File.join(dir, "tree") } }

    before do
      FileUtils.mkdir_p(File.join(dir, "tree"))
      File.write(File.join(dir, "tree/a"), "xy")
    end

    it "prints the list" do
      expect { run_task("manifest") }.to output("a\t2\0").to_stdout
    end

    context "with OUTPUT" do
      let(:env) { super().merge("OUTPUT" => File.join(dir, "list.tsv")) }

      it "writes the list to a file" do
        expect { run_task("manifest") }.to output(/Wrote 1 files/).to_stdout
        expect(File.read(File.join(dir, "list.tsv"))).to eq("a\t2\0")
      end
    end
  end

  describe "verify" do
    let(:env) { { "SOURCE_MANIFEST" => File.join(dir, "source.tsv"), "DESTINATION_MANIFEST" => File.join(dir, "destination.tsv") } }
    let(:destination) { "a\t1\0" }

    before do
      File.write(File.join(dir, "source.tsv"), "a\t1\0")
      File.write(File.join(dir, "destination.tsv"), destination)
    end

    it "passes when the lists match" do
      expect { run_task("verify") }.to output(/RESULT: match/).to_stdout
    end

    context "when the lists differ" do
      let(:destination) { "a\t2\0" }

      it "says so" do
        expect { exit_status("verify") }.to output(/RESULT: MISMATCH/).to_stdout
      end

      it "exits 1" do
        status = nil
        expect { status = exit_status("verify") }.to output.to_stdout
        expect(status).to eq(1)
      end
    end
  end
end

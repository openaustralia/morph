# typed: false
# frozen_string_literal: true

require "spec_helper"

RSpec.describe Morph::SqliteMigration::Sync do
  subject(:sync) { described_class.new(**options) }

  let(:mode) { :bulk }
  let(:options) do
    { source: "olduser@old.example.org:/srv/scrapers", destination: "/srv/www/data/scrapers", mode: mode,
      bwlimit: 10_000, max_delete: 50, hostname: "morph2026", runner: runner }
  end
  # Output in the format of rsync 3.x --stats
  let(:output) do
    <<~OUT
      Number of files: 1,204 (reg: 1,000, dir: 204)
      Number of regular files transferred: 12
      Total file size: 5,000,000,000 bytes
      Total transferred file size: 1,500,000 bytes
      Total bytes sent: 1,234
      Total bytes received: 1,501,000
    OUT
  end
  let(:status) { 0 }
  let(:runner) do
    lambda do |_argv, on_line|
      output.each_line { |line| on_line.call(line) }
      status
    end
  end

  describe ".new" do
    def error_with(**changes)
      raise_error(described_class::Error, changes.delete(:message)).tap { options.merge!(changes) }
    end

    it "needs a source" do
      expect { sync }.to error_with(source: "", message: /source is required/)
    end

    it "needs a destination" do
      expect { sync }.to error_with(destination: " ", message: /destination is required/)
    end

    it "needs a known mode" do
      expect { sync }.to error_with(mode: :other, message: /mode/)
    end

    it "needs a speed limit" do
      expect { sync }.to error_with(bwlimit: nil, message: /speed limit/)
    end

    it "refuses a password in a location" do
      expect { sync }.to error_with(source: "rsync://olduser:fictional@old.example.org/x", message: /password/)
    end

    ["/", "old.example.org:/", "olduser@old.example.org://"].each do |source|
      it "refuses #{source} as the source" do
        expect { sync }.to error_with(source: source, message: /not a whole disk/)
      end
    end

    it "refuses a destination on another server" do
      expect { sync }.to error_with(destination: "old.example.org:/srv/scrapers", message: /on this server/)
    end

    it "refuses an rsync:// destination" do
      expect { sync }.to error_with(destination: "rsync://old.example.org/x", message: /on this server/)
    end

    it "refuses to run on any other machine" do
      expect { sync }.to error_with(hostname: "old", message: /only morph2026 is allowed/)
    end

    context "without max_delete" do
      before { options[:max_delete] = nil }

      it "allows a bulk copy" do
        expect { sync }.not_to raise_error
      end

      it "refuses a delta" do
        expect { sync }.to error_with(mode: :delta, message: /max_delete/)
      end
    end
  end

  describe "#command" do
    subject(:command) { sync.command }

    it "copies the contents, with a speed limit" do
      expect(command).to eq(
        %w[rsync -a --inplace --stats --bwlimit=10000 olduser@old.example.org:/srv/scrapers/ /srv/www/data/scrapers/]
      )
    end

    context "with an ssh command" do
      before { options[:ssh_command] = "ssh -i /home/deploy/.ssh/fictional_key" }

      it "passes it to rsync as one argument" do
        expect(command.each_cons(2)).to include(["-e", "ssh -i /home/deploy/.ssh/fictional_key"])
      end
    end

    context "when it is a dry run" do
      before { options[:dry_run] = true }

      it "lists the changes without making them" do
        expect(command).to include("--dry-run", "--itemize-changes")
      end
    end

    context "when it is the delta" do
      let(:mode) { :delta }

      it "deletes, up to the limit" do
        expect(command).to include("--delete", "--max-delete=50")
      end
    end
  end

  describe "#display_command" do
    it "leaves out the login" do
      expect(sync.display_command).not_to include("olduser")
    end
  end

  describe "#run" do
    subject(:result) { sync.run }

    it "counts the files copied" do
      expect(result.files_transferred).to eq(12)
    end

    it "adds up the bytes sent and received" do
      expect(result.wire_bytes).to eq(1_502_234)
    end

    it "works out the speed" do
      expect(result.bytes_per_second).to be_positive
    end

    it "passes each line to the caller" do
      expect { |block| sync.run(&block) }.to yield_control.exactly(6).times
    end

    it "leaves the login out of the record" do
      expect(result.to_record.values.join(" ")).not_to include("olduser")
    end

    it "records that it was a real copy" do
      expect(result.to_record[:dry_run]).to be false
    end

    context "when it is a dry run" do
      before { options[:dry_run] = true }

      it "says so in the summary" do
        expect(result.summary).to include("dry run, nothing copied")
      end
    end

    context "when a file name is not valid UTF-8" do
      let(:output) { "caf\xE9.rb\nNumber of regular files transferred: 1\n" }

      it "still reads the figures" do
        expect(result.files_transferred).to eq(1)
      end
    end

    context "without figures in the output" do
      let(:output) { "sending incremental file list\n" }

      it "leaves the speed unknown" do
        expect(result.bytes_per_second).to be_nil
      end
    end

    context "when files vanish" do
      let(:status) { 24 }

      it "warns during a bulk copy" do
        expect(result.warning).to include("vanished")
      end

      it "fails in the delta" do
        options[:mode] = :delta
        expect { result }.to raise_error(described_class::Error, /status 24/)
      end
    end

    context "when some files can't be copied" do
      let(:status) { 23 }

      it "fails with a hint" do
        expect { result }.to raise_error(described_class::Error, /some files could not be copied/)
      end
    end

    context "when there are too many to delete" do
      let(:mode) { :delta }
      let(:status) { 25 }

      it "fails with a hint" do
        expect { result }.to raise_error(described_class::Error, /stopped by max_delete/)
      end
    end

    context "when rsync is not installed" do
      let(:runner) { ->(_argv, _on_line) { raise Errno::ENOENT, "rsync" } }

      it "says so" do
        expect { result }.to raise_error(described_class::Error, /could not run rsync/)
      end
    end
  end

  describe ".positive_integer" do
    it "reads a whole number" do
      expect(described_class.positive_integer("X", "50")).to eq(50)
    end

    it "reads a leading zero as decimal" do
      expect(described_class.positive_integer("X", "010")).to eq(10)
    end

    [nil, " "].each do |value|
      it "treats #{value.inspect} as not set" do
        expect(described_class.positive_integer("X", value)).to be_nil
      end
    end

    %w[abc two00 0 -5 1.5].each do |value|
      it "refuses #{value}" do
        expect { described_class.positive_integer("MAX_DELETE", value) }.to raise_error(described_class::Error, /MAX_DELETE/)
      end
    end
  end

  describe ".parse_stats" do
    it "reads the wording of older versions" do
      expect(described_class.parse_stats("Number of files transferred: 7\n")).to eq(files_transferred: 7)
    end
  end

  describe "DEFAULT_RUNNER" do
    it "returns the exit status" do
      expect(described_class::DEFAULT_RUNNER.call(["sh", "-c", "exit 3"], ->(_line) {})).to eq(3)
    end

    it "passes the output on" do
      expect { |block| described_class::DEFAULT_RUNNER.call(%w[echo hello], block.to_proc) }.to yield_with_args("hello\n")
    end
  end
end

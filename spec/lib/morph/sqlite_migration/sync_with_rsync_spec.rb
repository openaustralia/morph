# typed: false
# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

# Copies between two temporary folders with the real rsync. Everything else is in sync_spec.rb.
RSpec.describe Morph::SqliteMigration::Sync, skip: (system("rsync --version", out: File::NULL, err: File::NULL) ? false : "rsync is not installed") do
  let(:dir) { Dir.mktmpdir }
  let(:source) { File.join(dir, "source") }
  let(:destination) { File.join(dir, "destination") }

  before do
    FileUtils.mkdir_p([source, destination])
    File.write(File.join(source, "data.sqlite"), "new")
    File.write(File.join(destination, "data.sqlite-journal"), "left over")
  end

  after { FileUtils.remove_entry(dir) }

  def copy(mode, **options)
    described_class.new(source: source, destination: destination, mode: mode, bwlimit: 10_000, max_delete: 5,
                        hostname: "morph2026", **options).run
  end

  describe "#run" do
    it "copies new files" do
      copy(:bulk)
      expect(File.read(File.join(destination, "data.sqlite"))).to eq("new")
    end

    it "updates a database that has changed" do
      copy(:bulk)
      File.write(File.join(source, "data.sqlite"), "newer data")
      copy(:delta)
      expect(File.read(File.join(destination, "data.sqlite"))).to eq("newer data")
    end

    it "keeps leftover files in a bulk copy" do
      copy(:bulk)
      expect(File).to exist(File.join(destination, "data.sqlite-journal"))
    end

    it "removes leftover journals in the delta" do
      copy(:delta)
      expect(File).not_to exist(File.join(destination, "data.sqlite-journal"))
    end

    it "changes nothing in a dry run" do
      copy(:delta, dry_run: true)
      expect(Dir.children(destination)).to eq(["data.sqlite-journal"])
    end
  end
end

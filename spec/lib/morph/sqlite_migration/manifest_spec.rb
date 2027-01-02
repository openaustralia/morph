# typed: false
# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

RSpec.describe Morph::SqliteMigration::Manifest do
  def write(root, path, content)
    full = File.join(root, path)
    FileUtils.mkdir_p(File.dirname(full))
    File.write(full, content)
  end

  describe ".scan" do
    it "lists files but not symlinks" do
      Dir.mktmpdir do |root|
        write(root, "data/jane/scraper-one/data.sqlite", "12345")
        write(root, "repos/jane/scraper-one/scraper.rb", "abc")
        File.symlink("data/jane", File.join(root, "link"))

        manifest = described_class.scan(root)

        expect(manifest.sizes).to eq(
          "data/jane/scraper-one/data.sqlite" => 5,
          "repos/jane/scraper-one/scraper.rb" => 3
        )
      end
    end

    # db/scrapers is a symlink on a deployed server
    it "follows a root that is a symlink" do
      Dir.mktmpdir do |dir|
        write(dir, "shared/data/jane/one/data.sqlite", "12345")
        File.symlink(File.join(dir, "shared"), File.join(dir, "scrapers"))

        expect(described_class.scan(File.join(dir, "scrapers")).sizes).to eq("data/jane/one/data.sqlite" => 5)
      end
    end

    it "skips a file that vanishes" do
      Dir.mktmpdir do |root|
        write(root, "a", "1")
        write(root, "b", "22")
        allow(File).to receive(:lstat).and_call_original
        allow(File).to receive(:lstat).with(File.join(File.realpath(root), "a")).and_raise(Errno::ENOENT)

        expect(described_class.scan(root).sizes).to eq("b" => 2)
      end
    end

    it "does not change the directory it reads" do
      Dir.mktmpdir do |root|
        write(root, "data/a/b/data.sqlite", "x")
        before = Dir.glob("#{root}/**/*", File::FNM_DOTMATCH).sort

        described_class.scan(root)

        expect(Dir.glob("#{root}/**/*", File::FNM_DOTMATCH).sort).to eq(before)
      end
    end

    it "refuses a path that is not a directory" do
      expect { described_class.scan("/no/such/fictional/directory") }.to raise_error(ArgumentError, /not a directory/)
    end
  end

  describe ".parse" do
    # What the shell command in the docs prints on the old server
    it "reads each path and size" do
      expect(described_class.parse("data/jane/x/data.sqlite\t10\0").sizes).to eq("data/jane/x/data.sqlite" => 10)
    end

    it "keeps a tab in a file name" do
      expect(described_class.parse("odd\tname.rb\t7\0").sizes).to eq("odd\tname.rb" => 7)
    end

    ["just a path\0", "path\tlots\0"].each do |text|
      it "refuses #{text.inspect}" do
        expect { described_class.parse(text) }.to raise_error(ArgumentError, /record 1/)
      end
    end
  end

  describe "#to_s" do
    it "sorts by path" do
      expect(described_class.new("b" => 2, "a" => 1).to_s).to eq("a\t1\0b\t2\0")
    end

    ["new\nline.rb", "odd\tname.rb", "caf\u00e9.rb", "caf\xE9.rb"].each do |name|
      it "can be read back with #{name.inspect}" do
        Dir.mktmpdir do |root|
          write(root, name, "abc")
          manifest = described_class.scan(root)
          expect(described_class.parse(manifest.to_s).sizes).to eq(name.b => 3)
        end
      end
    end
  end

  describe "#summary" do
    it "adds up files and bytes by type" do
      manifest = described_class.new(
        "data/a/x/data.sqlite" => 100, "data/b/y/data.sqlite" => 50, "repos/a/x/scraper.rb" => 5, "stray" => 1
      )

      expect(manifest.summary).to include(
        files: 4, bytes: 156, sqlite_files: 2, sqlite_bytes: 150,
        data_files: 2, data_bytes: 150, repos_files: 1, repos_bytes: 5, "(top level)_files": 1
      )
    end
  end

  describe ".compare" do
    let(:source) { described_class.new("a" => 1, "b" => 2, "c" => 3) }

    it "matches identical manifests" do
      expect(described_class.compare(source, described_class.new(source.sizes.dup))).to be_match
    end

    context "when they differ" do
      subject(:comparison) { described_class.compare(source, described_class.new("a" => 1, "b" => 9, "d" => 4)) }

      it "does not match" do
        expect(comparison).not_to be_match
      end

      it "lists missing files" do
        expect(comparison.missing_from_destination).to eq(["c"])
      end

      it "lists extra files" do
        expect(comparison.extra_in_destination).to eq(["d"])
      end

      it "lists files of a different size" do
        expect(comparison.size_mismatches).to eq([["b", 2, 9]])
      end
    end
  end
end

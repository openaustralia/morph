# typed: false
# frozen_string_literal: true

require "spec_helper"

# The specs that build the starter templates need Docker, so CI skips them.
# These catch the mistakes that stop a brand new scraper from building or running.
describe Morph::Language do
  subject(:template) { described_class.new(language).default_template_directory }

  context "with the Ruby template" do
    let(:language) { :ruby }
    let(:gemfile) { Bundler::Dsl.new.tap { |dsl| dsl.eval_gemfile(File.join(template, "Gemfile")) } }
    let(:lockfile) { Bundler::LockfileParser.new(File.read(File.join(template, "Gemfile.lock"))) }

    def names_and_versions(dependencies)
      dependencies.map { |d| [d.name, d.requirement.to_s] }
    end

    # Scrapers are built in deployment mode, which fails if these two disagree
    it "has a lockfile that matches its Gemfile" do
      expect(names_and_versions(lockfile.dependencies.values)).to match_array(names_and_versions(gemfile.dependencies))
    end
  end

  context "with the Python template" do
    let(:language) { :python }

    # Without its own runtime.txt a scraper gets the default one, for Python 2.7.6
    it "asks for Python 3" do
      Dir.mktmpdir do |dir|
        Morph::Runner.add_config_defaults_to_directory(template, dir)
        expect(File.read(File.join(dir, "runtime.txt"))).to start_with "python-3."
      end
    end
  end

  context "when running the Ruby template" do
    let(:language) { :ruby }
    let(:page) { Nokogiri::HTML("<html><head><title> Example Domain </title></head></html>") }
    let(:scraperwiki) { double(save_sqlite: nil, select: [{ "id" => 1, "name" => "Example Domain" }]) }

    # morph's bundle doesn't have the template's gems, so stand in for them
    before do
      stub_const("ScraperWiki", scraperwiki)
      stub_const("Mechanize", double(new: double(get: page)))
      allow(Bundler).to receive(:require)
      # Ruby's own autoload also calls this, so only skip the template's gems
      allow(TOPLEVEL_BINDING.receiver).to receive(:require).and_call_original
      allow(TOPLEVEL_BINDING.receiver).to receive(:require).with("scraperwiki")
      allow(TOPLEVEL_BINDING.receiver).to receive(:require).with("mechanize")
      allow($stdout).to receive(:puts)

      # The template has its own Scraper class, which mustn't change morph's
      stub_const("Scraper", Class.new)
      load File.expand_path("scraper.rb", template)
      Scraper.run
    end

    it "saves the title of the page" do
      expect(scraperwiki).to have_received(:save_sqlite).with(["name"], { "name" => "Example Domain" })
    end

    it "prints what it saved" do
      expect($stdout).to have_received(:puts).with("1: Example Domain")
    end
  end
end

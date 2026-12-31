# typed: false
# frozen_string_literal: true

require "spec_helper"

# The specs that build the starter templates need Docker, so CI skips them.
# These catch the mistakes that stop a brand new scraper from building.
describe Morph::Language do
  let(:ruby_template) { described_class.new(:ruby).default_template_directory }
  let(:python_template) { described_class.new(:python).default_template_directory }

  # Scrapers are built in deployment mode, which fails if these two disagree
  it "has a Ruby Gemfile.lock that matches its Gemfile" do
    gemfile = Bundler::Dsl.new.tap { |dsl| dsl.eval_gemfile(File.join(ruby_template, "Gemfile")) }
    lockfile = Bundler::LockfileParser.new(File.read(File.join(ruby_template, "Gemfile.lock")))

    expect(lockfile.dependencies.values.map { |d| [d.name, d.requirement.to_s] })
      .to match_array(gemfile.dependencies.map { |d| [d.name, d.requirement.to_s] })
  end

  # Without its own runtime.txt a scraper gets the default one, for Python 2.7.6
  it "builds the Python template with Python 3" do
    Dir.mktmpdir do |dir|
      Morph::Runner.add_config_defaults_to_directory(python_template, dir)
      expect(File.read(File.join(dir, "runtime.txt"))).to start_with "python-3."
    end
  end
end

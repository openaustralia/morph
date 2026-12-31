# typed: false
# frozen_string_literal: true

require "spec_helper"

# Docker refuses to start any container if the profile blocks a system call that
# Docker itself needs, so an out of date profile stops every scraper.
describe Morph::DockerRunner do
  let(:rules) { JSON.parse(File.read("config/chrome.json"))["syscalls"] }

  it "allows the system calls that current Docker needs to start a container" do
    always_allowed = rules.select { |r| r["action"] == "SCMP_ACT_ALLOW" && (r.keys - %w[names action comment]).empty? }
    expect(always_allowed.flat_map { |r| r["names"] }).to include("statx", "openat2", "close_range", "faccessat2")
  end

  # glibc falls back to clone only if clone3 looks missing (ENOSYS, 38), see #1473
  it "tells programs that clone3 doesn't exist rather than isn't permitted" do
    expect(rules).to include(a_hash_including("names" => ["clone3"], "action" => "SCMP_ACT_ERRNO", "errnoRet" => 38))
  end

  it "starts a container with the profile, and lets Chrome use its sandbox", :docker do
    container = Docker::Container.create(
      "Cmd" => ["setpriv", "--reuid=1500", "--clear-groups", "google-chrome", "--headless", "--disable-gpu",
                "--user-data-dir=/tmp/chrome", "--dump-dom", "data:text/html,<p>rendered</p>"],
      "Image" => described_class.buildstep_image("heroku-24").id,
      "Env" => ["HOME=/tmp"],
      "HostConfig" => { "SecurityOpt" => ["seccomp=#{File.read('config/chrome.json')}"], "ShmSize" => 256 * 1024 * 1024 }
    )
    begin
      container.start
      container.wait(60)
      expect(container.logs(stdout: true)).to include("<p>rendered</p>")
    ensure
      container.delete(force: true)
    end
  end
end

# typed: false
# frozen_string_literal: true

require "spec_helper"

# Docker refuses to start any container if the profile blocks a system call that
# Docker itself needs, so an out of date profile stops every scraper.
describe Morph::DockerRunner do
  let(:profile) { File.read("config/chrome.json") }

  describe "seccomp profile" do
    subject(:rules) { JSON.parse(profile)["syscalls"] }

    let(:always_allowed) do
      rules.select { |r| r["action"] == "SCMP_ACT_ALLOW" && (r.keys - %w[names action comment]).empty? }
           .flat_map { |r| r["names"] }
    end

    it "allows the calls that Docker needs" do
      expect(always_allowed).to include("statx", "openat2", "close_range", "faccessat2")
    end

    # glibc falls back to clone only if clone3 looks missing (ENOSYS, 38), see #1473
    it "says that clone3 doesn't exist" do
      expect(rules).to include(a_hash_including("names" => ["clone3"], "action" => "SCMP_ACT_ERRNO", "errnoRet" => 38))
    end

    context "with a real container", :docker do
      let(:container) do
        Docker::Container.create(
          "Cmd" => ["setpriv", "--reuid=1500", "--clear-groups", "google-chrome", "--headless", "--disable-gpu",
                    "--user-data-dir=/tmp/chrome", "--dump-dom", "data:text/html,<p>rendered</p>"],
          "Image" => described_class.buildstep_image("heroku-24").id,
          "Env" => ["HOME=/tmp"],
          "HostConfig" => { "SecurityOpt" => ["seccomp=#{profile}"], "ShmSize" => 256 * 1024 * 1024 }
        )
      end

      after { container.delete(force: true) }

      it "lets Chrome use its sandbox" do
        container.start
        container.wait(60)
        expect(container.logs(stdout: true)).to include("<p>rendered</p>")
      end
    end
  end
end

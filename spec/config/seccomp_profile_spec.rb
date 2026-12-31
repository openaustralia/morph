# typed: false
# frozen_string_literal: true

require "spec_helper"

describe "config/chrome.json seccomp profile" do # rubocop:disable RSpec/DescribeClass
  let(:profile) { JSON.parse(Rails.root.join("config/chrome.json").read) }

  # Docker's default profile only allows these with extra capabilities. Without
  # them headless Chrome can't start its sandbox in a scraper container.
  %w[chroot clone setns unshare].each do |syscall|
    it "allows #{syscall} unconditionally" do
      expect(profile["syscalls"]).to include(
        satisfy do |rule|
          rule["names"].include?(syscall) && rule["action"] == "SCMP_ACT_ALLOW" &&
            rule.values_at("args", "includes", "excludes").all?(&:blank?)
        end
      )
    end
  end
end

# typed: false
# frozen_string_literal: true

require "spec_helper"

describe Morph::MysqlMigration::TargetGuard do
  let(:refusal) { Morph::MysqlMigration::TargetRefused }

  describe ".check_address!" do
    subject(:check) { described_class.check_address!(host) }

    context "with the live address" do
      let(:host) { described_class::LIVE_ADDRESS }

      it { expect { check }.to raise_error(refusal, /live morph.io server/) }
    end

    context "with a name that points to live" do
      let(:host) { "db.example.invalid" }

      before do
        allow(Addrinfo).to receive(:getaddrinfo).and_return([Addrinfo.tcp(described_class::LIVE_ADDRESS, 0)])
      end

      it { expect { check }.to raise_error(refusal) }
    end

    context "with another address" do
      let(:host) { "127.0.0.1" }

      it { expect { check }.not_to raise_error }
    end

    context "with a name that does not resolve" do
      let(:host) { "db.example.invalid" }

      before { allow(Addrinfo).to receive(:getaddrinfo).and_raise(SocketError) }

      it { expect { check }.not_to raise_error }
    end
  end

  describe ".check_server_name!" do
    subject(:check) { described_class.check_server_name!(client) }

    let(:client) { instance_double(Mysql2::Client, query: [[name]]) }

    context "with the new server's name" do
      let(:name) { "morph2026" }

      it { expect { check }.not_to raise_error }
    end

    ["morph", "morph.io", "localhost", ""].each do |other|
      context "with the name #{other.inspect}" do
        let(:name) { other }

        it { expect { check }.to raise_error(refusal, /could be the live server/) }
      end
    end
  end
end

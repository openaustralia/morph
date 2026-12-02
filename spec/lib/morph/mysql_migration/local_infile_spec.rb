# typed: false
# frozen_string_literal: true

require "spec_helper"

describe Morph::MysqlMigration::LocalInfile do
  subject(:local_infile) { described_class.new(client) }

  # Stands in for the server, so no spec changes a real server's setting
  let(:client_class) do
    Class.new do
      attr_reader :statements

      def initialize(enabled:, deny: [])
        @value = enabled ? 1 : 0
        @deny = deny
        @statements = []
      end

      def query(sql, **)
        @statements << sql
        raise Mysql2::Error, "Access denied; you need (at least one of) the SUPER or SYSTEM_VARIABLES_ADMIN privilege(s)" if @deny.any? { |d| sql.include?(d) }

        if sql.start_with?("SET GLOBAL")
          @value = sql[/= (\d)/, 1].to_i
          []
        else
          [[@value]]
        end
      end
    end
  end
  let(:client) { client_class.new(enabled: false) }

  def sets
    client.statements.grep(/\ASET GLOBAL/)
  end

  it "turns it on for the block and off again afterwards, returning the block's result" do
    seen = nil

    result = local_infile.while_enabled do
      seen = local_infile.enabled?
      :loaded
    end

    expect(result).to eq :loaded
    expect(seen).to be true
    expect(local_infile.enabled?).to be false
    expect(sets).to eq ["SET GLOBAL local_infile = 0", "SET GLOBAL local_infile = 1", "SET GLOBAL local_infile = 0"]
  end

  it "turns it off again when the block raises, and lets the error through" do
    expect { local_infile.while_enabled { raise "load failed" } }.to raise_error("load failed")

    expect(local_infile.enabled?).to be false
  end

  it "turns it off again when the block is interrupted" do
    expect { local_infile.while_enabled { raise Interrupt } }.to raise_error(Interrupt)

    expect(local_infile.enabled?).to be false
  end

  it "checks the privilege with a change that changes nothing, before anything is loaded" do
    local_infile.while_enabled { nil }
    already_on = client_class.new(enabled: true)
    described_class.new(already_on).while_enabled { nil }

    expect(sets.first).to eq "SET GLOBAL local_infile = 0"
    expect(already_on.statements.grep(/\ASET GLOBAL/).first).to eq "SET GLOBAL local_infile = 1"
  end

  context "without the privilege" do
    let(:client) { client_class.new(enabled: false, deny: ["SET GLOBAL"]) }

    it "stops before running the block, naming the privilege needed" do
      ran = false

      expect { local_infile.while_enabled { ran = true } }
        .to raise_error(Morph::MysqlMigration::LocalInfilePrivilegeMissing, /SYSTEM_VARIABLES_ADMIN.*SUPER/)

      expect(ran).to be false
      expect(sets).to eq ["SET GLOBAL local_infile = 0"]
    end
  end

  context "when it cannot be turned off again" do
    before do
      allow(client).to receive(:query).and_wrap_original do |original, sql, **kwargs|
        raise Mysql2::Error, "gone away" if sql == "SET GLOBAL local_infile = 0" && client.statements.include?("SET GLOBAL local_infile = 1")

        original.call(sql, **kwargs)
      end
    end

    it "fails loudly when the block succeeded, because the setting may be left on" do
      expect { local_infile.while_enabled { nil } }.to raise_error(/local_infile may still be ON/)
    end

    it "warns and keeps the block's own error when the block failed" do
      expect { local_infile.while_enabled { raise "load failed" } }
        .to raise_error("load failed").and output(/local_infile may still be ON/).to_stderr
    end
  end
end

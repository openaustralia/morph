# typed: false
# frozen_string_literal: true

require "spec_helper"
require "open3"

describe Morph::MysqlMigration::Shell do
  subject(:shell) { described_class.new(connection) }

  let(:connection) { Morph::MysqlMigration::Connection.from_url("mysql2://scraping:hunter2-placeholder@db.example.invalid:3306/scraping_production") }

  # Runs a script with real Python and a stand-in for MySQL Shell's `util`. Returns what was printed: the call
  # with its arguments, as MySQL Shell would receive them, then the marker.
  def run_python(script)
    stand_in = <<~PYTHON
      import json
      class Util:
          def __getattr__(self, name):
              return lambda *args: print(json.dumps([name, *args]))
      util = Util()
    PYTHON
    output, status = Open3.capture2e("python3", "-", stdin_data: stand_in + script)
    raise "the script failed: #{output}" unless status.success?

    output.lines(chomp: true)
  end

  def call_in(script)
    JSON.parse(run_python(script).first)
  end

  describe "#dump_script" do
    let(:script) { shell.dump_script(**settings) }
    let(:settings) do
      { schema: "scraping_production", tables: %w[owners log_lines], output_url: "/srv/dump", threads: 4, consistent: true,
        where: { "log_lines" => "run_id >= 100 OR run_id IN (1,2)" } }
    end

    it "dumps the named tables to the folder" do
      expect(call_in(script).first(4)).to eq(["dump_tables", "scraping_production", %w[owners log_lines], "/srv/dump"])
    end

    it "passes the options" do
      expect(call_in(script).last).to eq(
        "where" => { "scraping_production.log_lines" => "run_id >= 100 OR run_id IN (1,2)" },
        "consistent" => true, "compression" => "zstd", "threads" => 4, "dryRun" => false
      )
    end

    # So a script that stopped early is not taken for a finished one
    it "prints the marker last" do
      expect(run_python(script).last).to eq(described_class::OK_MARKER)
    end

    it "never contains the password" do
      expect(script).not_to include("hunter2")
    end

    context "when it is the archive" do
      before { settings.merge!(consistent: false, s3_options: { "s3BucketName" => "example-archive", "s3Region" => "ap-southeast-2" }) }

      it "adds the S3 settings" do
        expect(call_in(script).last).to include("s3BucketName" => "example-archive", "s3Region" => "ap-southeast-2")
      end

      it "does not take the global read lock" do
        expect(call_in(script).last).to include("consistent" => false)
      end
    end
  end

  describe "#load_script" do
    let(:script) { shell.load_script(**settings) }
    let(:settings) do
      { input_url: "/srv/dump", target_schema: "scraping_production", threads: 4, progress_file: "/srv/progress.json",
        load_ddl: true, load_data: false }
    end

    it "loads from the folder" do
      expect(call_in(script).first(2)).to eq(["load_dump", "/srv/dump"])
    end

    it "passes the options" do
      expect(call_in(script).last).to eq(
        "schema" => "scraping_production", "threads" => 4, "progressFile" => "/srv/progress.json", "loadDdl" => true,
        "loadData" => false, "ignoreVersion" => true, "dryRun" => false, "resetProgress" => false
      )
    end

    it "can reset old progress" do
      settings[:reset_progress] = true
      expect(call_in(script).last).to include("resetProgress" => true)
    end

    it "adds the S3 settings for the archive" do
      settings[:s3_options] = { "s3BucketName" => "example-archive" }
      expect(call_in(script).last).to include("s3BucketName" => "example-archive")
    end
  end

  describe "#upgrade_check_script" do
    let(:script) { shell.upgrade_check_script }

    it "checks the server for 8.4, as JSON" do
      expect(call_in(script)).to eq(
        ["check_for_server_upgrade", connection.shell_uri, { "targetVersion" => "8.4.0", "outputFormat" => "JSON" }]
      )
    end

    it "never contains the password" do
      expect(script).not_to include("hunter2")
    end
  end

  describe "#run" do
    subject(:shell) { described_class.new(connection, executable: executable.path) }

    # Stands in for mysqlsh: prints its process id, then keeps going as a long load does
    let(:executable) do
      Tempfile.create("fake-mysqlsh").tap do |file|
        file.write("#!/bin/sh\necho $$\nexec sleep 20\n")
        file.chmod(0o700)
        file.close
      end
    end

    after { File.unlink(executable.path) }

    it "stops mysqlsh when it is told to stop" do
      pid = nil
      allow($stdout).to receive(:print) do |line|
        pid = line.to_i
        raise SignalException, "TERM"
      end

      expect { Timeout.timeout(5) { shell.run("") } }.to raise_error(SignalException)
      expect { Process.kill(0, pid) }.to raise_error(Errno::ESRCH)
    end
  end
end

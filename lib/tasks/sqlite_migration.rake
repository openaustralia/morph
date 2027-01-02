# typed: strict
# frozen_string_literal: true

# Putting rake tasks inside a class to keep sorbet happy
class SqliteMigrationRake
  extend T::Sig
  extend Rake::DSL

  # Settings come from the environment so nothing sensitive is typed into a
  # command line that lands in shell history or a process list.
  sig { params(mode: Symbol).void }
  def self.sync(mode)
    # Read-only mode goes off when the new server becomes the live site. After that, a copy would
    # overwrite new data with the old server's.
    raise Morph::SqliteMigration::Sync::Error, "the site is not in read-only mode, so its data could be in use" unless SiteSetting.read_only_mode

    sync = Morph::SqliteMigration::Sync.new(
      source: ENV.fetch("SQLITE_SOURCE", ""),
      destination: ENV.fetch("SQLITE_DESTINATION", ""),
      mode: mode,
      max_delete: Morph::SqliteMigration::Sync.positive_integer("MAX_DELETE", ENV.fetch("MAX_DELETE", nil)),
      bwlimit: Morph::SqliteMigration::Sync.positive_integer("BWLIMIT_KBPS", ENV.fetch("BWLIMIT_KBPS", nil)),
      ssh_command: ENV.fetch("SSH_COMMAND", nil),
      dry_run: ENV["DRY_RUN"] == "1"
    )
    puts "Running: #{sync.display_command}"
    result = sync.run { |line| puts line }
    record(result)
  rescue Morph::SqliteMigration::Sync::Error => e
    abort "#{mode} copy failed: #{e.message}"
  end

  sig { params(result: Morph::SqliteMigration::Sync::Result).void }
  def self.record(result)
    puts
    puts result.summary
    log_file = ENV.fetch("LOG_FILE", nil)
    return unless log_file

    File.open(log_file, "a") { |f| f.puts(JSON.generate(result.to_record)) }
    puts "Recorded in #{log_file}"
  end

  namespace :app do
    namespace :sqlite_migration do
      desc "Bulk copy of the scraper SQLite files and repos with rsync (SQLITE_SOURCE, SQLITE_DESTINATION, " \
           "BWLIMIT_KBPS; optional SSH_COMMAND, DRY_RUN=1, LOG_FILE). Safe to re-run: it resumes. Never deletes."
      task bulk: :environment do
        SqliteMigrationRake.sync(:bulk)
      end

      desc "Final delta copy inside the cutover window, after the freeze. Settings as for bulk, plus MAX_DELETE=N, " \
           "the most files it may remove. It removes files that are no longer on the old server."
      task delta: :environment do
        SqliteMigrationRake.sync(:delta)
      end

      desc "List every file under DIR (default db/scrapers) as path<TAB>size, each ending in a null byte, to OUTPUT or stdout. Read only."
      task manifest: :environment do
        manifest = Morph::SqliteMigration::Manifest.scan(ENV.fetch("DIR", "db/scrapers"))
        if ENV["OUTPUT"]
          File.binwrite(ENV.fetch("OUTPUT"), manifest.to_s)
          puts "Wrote #{manifest.sizes.size} files to #{ENV.fetch('OUTPUT')}"
        else
          print manifest
        end
      end

      desc "Compare SOURCE_MANIFEST with DESTINATION_MANIFEST (file counts and sizes). Exits 1 on any difference."
      task verify: :environment do
        read_manifest = ->(var) { Morph::SqliteMigration::Manifest.parse(File.binread(ENV.fetch(var))) }
        comparison = Morph::SqliteMigration::Manifest.compare(read_manifest.call("SOURCE_MANIFEST"), read_manifest.call("DESTINATION_MANIFEST"))
        print Morph::SqliteMigration::ComparisonReport.new(comparison)
        exit(1) unless comparison.match?
      end
    end
  end
end

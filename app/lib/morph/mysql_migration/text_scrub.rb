# typed: strict
# frozen_string_literal: true

require "fileutils"
require "json"

module Morph
  module MysqlMigration
    # Replaces free-text and profile columns that can hold real people's words, names or addresses with fixed text.
    # Part of Scrub, and only ever run through it, so it inherits the rehearsal-only refusal.
    #
    # log_lines is about 111 GB, so no table is updated in one statement. Each is walked in ranges of primary keys
    # (MYSQL_MIGRATION_SCRUB_BATCH_ROWS ids at a time), each range is a short transaction with a small undo log, and the
    # last finished id is written to a progress file so an interrupted scrub carries on where it stopped. Every range is
    # checked as soon as it is updated, while its pages are still cached, so nothing needs a second pass over the table.
    # An empty value (NULL or an empty string) stays as it was, and a value already replaced is left alone, so running
    # it again is harmless.
    class TextScrub
      extend T::Sig

      # table => { column => SQL expression for the replacement }. A column added here needs the same in docs/mysql_migration.md.
      COLUMNS = T.let(
        {
          "log_lines" => { "text" => "'Log output removed for rehearsal'" },
          "api_queries" => { "query" => "'Query removed for rehearsal'" },
          "domains" => { "meta" => "'Description removed for rehearsal'", "title" => "'Title removed for rehearsal'" },
          "active_admin_comments" => { "body" => "'Comment removed for rehearsal'" },
          "owners" => {
            "name" => "'Scrubbed owner'",
            # Distinct, because friendly_id finds an owner by nickname
            "nickname" => "CONCAT('owner-', id)",
            "blog" => "'https://example.invalid/'",
            "company" => "'Scrubbed company'",
            "gravatar_url" => "'https://example.invalid/gravatar.png'"
          }
        }.freeze,
        T::Hash[String, T::Hash[String, String]]
      )

      PROGRESS_INTERVAL_SECONDS = 10

      sig { returns(T::Hash[String, Float]) }
      attr_reader :timings

      sig { params(client: T.untyped, progress_path: String, batch_rows: Integer).void }
      def initialize(client, progress_path:, batch_rows:)
        @client = client
        @progress_path = progress_path
        @batch_rows = batch_rows
        @timings = T.let({}, T::Hash[String, Float])
      end

      # Returns the number of rows visited per table
      sig { returns(T::Hash[String, Integer]) }
      def run!
        done = progress
        result = COLUMNS.to_h do |table, columns|
          started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          rows = scrub_table(table, columns, done)
          @timings[table] = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).round(2)
          [table, rows]
        end
        FileUtils.rm_f(@progress_path)
        result
      end

      # Walks every table again and names the first range that still holds a value that is not a placeholder
      sig { returns(T::Array[String]) }
      def remaining_real_values
        COLUMNS.flat_map do |table, columns|
          columns.keys.filter_map do |column|
            first = each_range(table).find { |from, to| real_values?(table, { column => columns.fetch(column) }, from, to) }
            "#{table}.#{column} still holds real values from id #{first.first}" if first
          end
        end
      end

      private

      sig { params(table: String, columns: T::Hash[String, String], done: T::Hash[String, Integer]).returns(Integer) }
      def scrub_table(table, columns, done)
        min, max = bounds(table)
        return 0 if min.nil? || max.nil?

        from = [min, done.fetch(table, min - 1) + 1].max
        visited = 0
        last_printed = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        while from <= max
          to = from + @batch_rows - 1
          visited += update_range(table, columns, from, to)
          raise "#{table} ids #{from} to #{to} still hold real values after the scrub" if real_values?(table, columns, from, to)

          done[table] = to
          save_progress(done)
          now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          if now - last_printed >= PROGRESS_INTERVAL_SECONDS || to >= max
            $stdout.puts "scrub #{table}: ids up to #{[to, max].min} of #{max} done"
            last_printed = now
          end
          from = to + 1
        end
        visited
      end

      sig { params(table: String, columns: T::Hash[String, String], from: Integer, to: Integer).returns(Integer) }
      def update_range(table, columns, from, to)
        assignments = columns.map { |column, replacement| "`#{column}` = IF(`#{column}` IS NULL OR `#{column}` = '', `#{column}`, #{replacement})" }
        @client.query("UPDATE `#{table}` SET #{assignments.join(', ')} WHERE id BETWEEN #{from} AND #{to}")
        @client.affected_rows
      end

      sig { params(table: String, columns: T::Hash[String, String], from: Integer, to: Integer).returns(T::Boolean) }
      def real_values?(table, columns, from, to)
        bad = columns.map { |column, replacement| "(`#{column}` IS NOT NULL AND `#{column}` <> '' AND `#{column}` <> #{replacement})" }
        @client.query("SELECT 1 FROM `#{table}` WHERE id BETWEEN #{from} AND #{to} AND (#{bad.join(' OR ')}) LIMIT 1").any?
      end

      sig { params(table: String).returns(T::Enumerator[[Integer, Integer]]) }
      def each_range(table)
        min, max = bounds(table)
        Enumerator.new do |yielder|
          from = min
          while min && max && from <= max
            yielder << [from, from + @batch_rows - 1]
            from += @batch_rows
          end
        end
      end

      sig { params(table: String).returns([T.nilable(Integer), T.nilable(Integer)]) }
      def bounds(table)
        min, max = @client.query("SELECT MIN(id), MAX(id) FROM `#{table}`", as: :array).first
        [min&.to_i, max&.to_i]
      end

      sig { returns(T::Hash[String, Integer]) }
      def progress
        File.exist?(@progress_path) ? JSON.parse(File.read(@progress_path)) : {}
      end

      sig { params(done: T::Hash[String, Integer]).void }
      def save_progress(done)
        FileUtils.mkdir_p(File.dirname(@progress_path))
        File.write("#{@progress_path}.tmp", JSON.generate(done))
        File.rename("#{@progress_path}.tmp", @progress_path)
      end
    end
  end
end

# frozen_string_literal: true

json.partial! "api/scrapers/scraper", scraper: @scraper
json.last_finished_run do
  @last_finished_run ? json.partial!("api/scrapers/run", run: @last_finished_run) : json.nil!
end
database = @scraper.database
json.tables database.table_names_safe do |table|
  json.name table
  json.columns database.column_names(table)
end
json.extract! @scraper, :description, :github_url, :git_url, :created_at, :platform, :memory_mb, :sqlite_db_size
if @log_lines
  json.last_log_lines @log_lines do |line|
    json.extract! line, :stream, :timestamp, :text
  end
end

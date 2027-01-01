# frozen_string_literal: true

json.extract! scraper, :full_name, :name
json.owner scraper.owner.nickname
json.private scraper.private
json.auto_run scraper.auto_run
json.language scraper.language&.key
json.running scraper.running? || false
json.requires_attention scraper.requires_attention?
json.last_run do
  scraper.last_run ? json.partial!("api/scrapers/run", run: scraper.last_run) : json.nil!
end
json.updated_at scraper.updated_at

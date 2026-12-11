# frozen_string_literal: true

# Same paging shape as the PlanningAlerts v2 applications API
json.scraper_count @scrapers.total_count
json.page_count @scrapers.total_pages
json.scrapers @scrapers, partial: "api/scrapers/scraper", as: :scraper

# typed: strict
# frozen_string_literal: true

module Api
  # Scraper and run status as JSON, for admins' tools such as Plannies Mate.
  # Authenticates with an API key the same way as the data API.
  class ScrapersController < ApplicationController
    extend T::Sig

    MAX_PER_PAGE = 100
    MAX_LOG_LINES = 1000

    # API calls are stateless, so don't store them as the page to return to
    skip_after_action :store_location
    before_action :authenticate_admin_api_key

    rescue_from ActiveRecord::RecordNotFound, with: :not_found

    sig { void }
    def index
      owner = Owner.friendly.find(params[:owner_id])
      scrapers = owner.scrapers.accessible_by(current_ability, :read)
                      .includes(:owner).order(:name)
                      .page(params[:page]).per(per_page)
      preload_last_runs(scrapers.to_a)
      @scrapers = T.let(scrapers, T.untyped)
    end

    sig { void }
    def show
      scraper = Scraper.friendly.find(params[:id])
      # Don't reveal that a scraper exists to someone who can't see it
      raise ActiveRecord::RecordNotFound if cannot?(:read, scraper)

      @scraper = T.let(scraper, T.nilable(Scraper))
      @last_finished_run = T.let(scraper.finished_runs.first, T.nilable(Run))
      @log_lines = T.let(log_lines(@last_finished_run), T.nilable(T::Array[LogLine]))
    end

    private

    sig { void }
    def authenticate_admin_api_key
      key = T.cast(request.headers["HTTP_X_API_KEY"] || params[:key], T.nilable(String))
      return render_error("API key is missing", :unauthorized) if key.blank?

      @current_owner = T.let(Owner.find_by(api_key: key), T.nilable(Owner))
      if @current_owner.nil?
        render_error "API key is not valid", :unauthorized
      elsif !@current_owner.admin?
        render_error "API key does not belong to an admin", :forbidden
      end
    end

    sig { returns(Ability) }
    def current_ability
      @current_ability ||= T.let(ScraperAbility.new(@current_owner), T.nilable(ScraperAbility))
    end

    sig { returns(Integer) }
    def per_page
      count = positive_integer_param(:count)
      count ? [count, MAX_PER_PAGE].min : MAX_PER_PAGE
    end

    sig { params(name: Symbol).returns(T.nilable(Integer)) }
    def positive_integer_param(name)
      value = T.let(Integer(params[name].to_s, 10, exception: false), T.nilable(Integer))
      value if value&.positive?
    end

    # One query for the whole page. includes(:last_run) would load every run of
    # every scraper, because last_run is an ordered has_one.
    sig { params(scrapers: T::Array[Scraper]).void }
    def preload_last_runs(scrapers)
      latest = Run.where(scraper_id: scrapers.map(&:id)).group(:scraper_id).select("scraper_id, MAX(queued_at) AS queued_at")
      runs = Run.joins("INNER JOIN (#{latest.to_sql}) latest " \
                       "ON runs.scraper_id = latest.scraper_id AND runs.queued_at = latest.queued_at")
                .index_by(&:scraper_id)
      scrapers.each { |scraper| scraper.association(:last_run).target = runs[scraper.id] }
    end

    # The last N lines (oldest first), when last_log_lines is a positive whole number
    sig { params(run: T.nilable(Run)).returns(T.nilable(T::Array[LogLine])) }
    def log_lines(run)
      lines = positive_integer_param(:last_log_lines)
      return if lines.nil?
      return [] if run.nil?

      log = run.log_lines
      log = log.where(stream: params[:streams].to_s.split(",")) if params[:streams].present?
      log.order(id: :desc).limit([lines, MAX_LOG_LINES].min).to_a.reverse
    end

    sig { params(_exception: ActiveRecord::RecordNotFound).void }
    def not_found(_exception)
      render_error "not found", :not_found
    end

    sig { params(message: String, status: Symbol).void }
    def render_error(message, status)
      render json: { error: message }, status: status
    end
  end
end

class PagesController < ApplicationController
  skip_authentication only: %i[redis_configuration_error privacy terms]
  before_action :ensure_intro_guest!, only: :intro

  # Home's cards, top to bottom (docs/specs/home.spec.html#cards).
  def dashboard
    if Current.user&.ui_layout_intro?
      redirect_to chats_path and return
    end

    @freshness = Family::DataFreshness.new(Current.family)
    @pace_budget = Budget.find_existing(Current.family, start_date: Date.current, user: Current.user)
    @cash_short_on = Insight::Generators::CashFlowWarningGenerator.new(Current.family).short_on
    @uncategorized_count = Current.annotatable_entries.uncategorized_transactions.count
    # Goals is a preview feature: without it there is no page for the card to open.
    @show_goal = preview_features_enabled?
    @top_goal = Goal.first_active_for(Current.family) if @show_goal
    @next_income = next_income unless Current.family.recurring_transactions_disabled?

    @breadcrumbs = [ [ t("breadcrumbs.home"), root_path ], [ t("breadcrumbs.dashboard"), nil ] ]
  end

  def intro
    @breadcrumbs = [ [ t("breadcrumbs.home"), chats_path ], [ t("breadcrumbs.intro"), nil ] ]
  end

  def changelog
    @breadcrumbs = [ [ t("breadcrumbs.home"), root_path ], [ t("breadcrumbs.changelog"), nil ] ]
    @release_notes = github_provider.fetch_latest_release_notes

    # Fallback if no release notes are available
    if @release_notes.nil?
      @release_notes = {
        avatar: "https://github.com/we-promise.png",
        username: "we-promise",
        name: t("pages.release_notes_unavailable.name"),
        published_at: Date.current,
        body: t("pages.release_notes_unavailable.body_html")
      }
    end

    render layout: "settings"
  end

  def feedback
    @breadcrumbs = [ [ t("breadcrumbs.home"), root_path ], [ t("breadcrumbs.feedback"), nil ] ]
    render layout: "settings"
  end

  def redis_configuration_error
    render layout: "blank"
  end

  def privacy
    render layout: "blank"
  end

  def terms
    render layout: "blank"
  end

  private
    # The next expected occurrence of declared income, as Bills reads it.
    def next_income
      RecurringTransaction::PaycheckPlanner.new(Current.family, user: Current.user)
        .next_income_by_series.values.min_by(&:due_on)
    end

    def github_provider
      Provider::Registry.get_provider(:github)
    end

    def ensure_intro_guest!
      return if Current.user&.guest?

      redirect_to root_path, alert: t("pages.intro.not_authorized", default: "Intro is only available to guest users.")
    end
end

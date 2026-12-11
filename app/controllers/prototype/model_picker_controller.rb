# frozen_string_literal: true

module Prototype
  # Serves the interactive Round 1 model picker prototype at /prototype/model-picker
  # (and ?direction=header-sheet) in development and test only.
  class ModelPickerController < ApplicationController
    skip_authentication
    skip_before_action :require_onboarding_and_upgrade
    skip_before_action :sync_family

    before_action :ensure_non_production!
    before_action :sign_in_prototype_user!

    def show
      @direction = params[:direction] == "header-sheet" ? "header-sheet" : "popover"
      @chat = ModelPickerScript.load_chat!(Current.user)
      @model_picker = ModelPickerScript.sample_catalog
      @last_viewed_chat = @chat
      @pending_release_tag = nil

      load_home_dashboard
    end

    private
      def ensure_non_production!
        raise ActionController::RoutingError, "Not Found" unless Rails.env.development? || Rails.env.test?
      end

      def sign_in_prototype_user!
        user = ModelPickerScript.seed_user!
        session_record = user.sessions.order(created_at: :desc).first || user.sessions.create!
        Current.session = session_record
        cookies.signed.permanent[:session_token] = { value: session_record.id, httponly: true }
      end

      def load_home_dashboard
        @freshness = Family::DataFreshness.new(Current.family)
        @pace_budget = Budget.find_existing(Current.family, start_date: Date.current, user: Current.user)
        @cash_short_on = nil
        @uncategorized_count = 0
        @show_goal = false
        @top_goal = nil
        @next_income = nil
        @breadcrumbs = [ [ t("breadcrumbs.home"), root_path ], [ t("breadcrumbs.dashboard"), nil ] ]
      end
  end
end

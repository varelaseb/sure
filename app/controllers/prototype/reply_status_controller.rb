module Prototype
  # Serves the interactive live-status prototype at /prototype/reply-status in development and test only.
  class ReplyStatusController < ApplicationController
    skip_authentication
    skip_before_action :require_onboarding_and_upgrade
    skip_before_action :sync_family

    before_action :ensure_non_production!
    before_action :sign_in_prototype_user!

    def show
      @direction = params[:direction] == "steps" ? "steps" : "line"
      @pace = parse_pace(params[:pace])
      @chat, @assistant_message = ReplyStatusScript.start_run!(Current.user)
      @last_viewed_chat = @chat
      @pending_release_tag = nil
      @prototype_mode = true
      @status_phase = "thinking"

      load_home_dashboard
    end

    def step
      @direction = params[:direction] == "steps" ? "steps" : "line"
      index = Integer(params[:step], 10)
      return head(:not_found) unless index.between?(0, ReplyStatusScript::STEPS.length - 1)

      @chat = Current.user.chats.find(params[:run])
      @assistant_message = @chat.messages.where(type: "AssistantMessage").ordered.last
      return head(:not_found) unless @assistant_message

      @result = ReplyStatusScript.apply_step!(
        assistant_message: @assistant_message,
        index: index,
        direction: @direction
      )

      respond_to do |format|
        format.turbo_stream
        format.html { head :ok }
      end
    rescue ArgumentError, TypeError
      head :bad_request
    end

    private
      def ensure_non_production!
        raise ActionController::RoutingError, "Not Found" unless Rails.env.development? || Rails.env.test?
      end

      def sign_in_prototype_user!
        user = ReplyStatusScript.seed_user!
        session_record = user.sessions.order(created_at: :desc).first || user.sessions.create!
        Current.session = session_record
        cookies.signed.permanent[:session_token] = { value: session_record.id, httponly: true }
      end

      def load_home_dashboard
        @freshness = Family::DataFreshness.new(Current.family)
        @pace_budget = Budget.find_existing(Current.family, start_date: Date.current, user: Current.user)
        @cash_short_on = nil
        @uncategorized_count = 411
        @show_goal = false
        @top_goal = nil
        @next_income = nil
        @breadcrumbs = [ [ t("breadcrumbs.home"), root_path ], [ t("breadcrumbs.dashboard"), nil ] ]
      end

      def parse_pace(raw)
        return 1.0 if raw.blank?

        value = Float(raw)
        value.positive? ? value.clamp(0.01, 4.0) : 1.0
      rescue ArgumentError, TypeError
        1.0
      end
  end
end

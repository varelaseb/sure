module Prototype
  # Serves the interactive mid-reply steering prototype at /prototype/mid-reply-steer
  # in development and test only. All step updates use GET Turbo Streams so the flow
  # works both directly and through Spec Chat's GET-only prototype proxy.
  class MidReplySteerController < ApplicationController
    skip_authentication
    skip_before_action :require_onboarding_and_upgrade
    skip_before_action :sync_family

    before_action :ensure_non_production!
    before_action :sign_in_prototype_user!

    def show
      @direction = parse_direction(params[:direction])
      @pace = parse_pace(params[:pace])
      @chat, @assistant_message = MidReplySteerScript.start_run!(Current.user)
      @last_viewed_chat = @chat
      @pending_release_tag = nil
      @prototype_mode = true

      load_home_dashboard
    end

    def step
      @direction = parse_direction(params[:direction])
      @phase = params[:phase].to_s
      @chat = Current.user.chats.find(params[:run])

      case @phase
      when "queue"
        @queued_message, @queued_messages = MidReplySteerScript.queue_steer!(
          chat: @chat,
          content: params[:content].to_s
        )
        return head(:unprocessable_entity) unless @queued_message
      when "taken"
        @take_result = MidReplySteerScript.take_steer!(chat: @chat)
      when "done"
        @steered_assistant_message = MidReplySteerScript.finish_steer!(chat: @chat)
        return head(:not_found) unless @steered_assistant_message
      else
        return head(:bad_request)
      end

      respond_to do |format|
        format.turbo_stream
        format.html { head :ok }
      end
    end

    private
      def ensure_non_production!
        raise ActionController::RoutingError, "Not Found" unless Rails.env.development? || Rails.env.test?
      end

      def sign_in_prototype_user!
        user = MidReplySteerScript.seed_user!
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

      def parse_direction(raw)
        raw == "in-thread" ? "in-thread" : "queued-strip"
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

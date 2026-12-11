module Prototype
  # Serves the interactive phone chat-back prototype at /prototype/chat-back and
  # /prototype/chat-back/chats/:id in development and test only. All navigation
  # uses GET Turbo Drive full-page visits so browser history advances cleanly
  # from threads list -> open chat and pops back on Back.
  class ChatBackController < ApplicationController
    skip_authentication
    skip_before_action :require_onboarding_and_upgrade
    skip_before_action :sync_family

    before_action :ensure_non_production!
    before_action :sign_in_prototype_user!
    before_action :set_prototype_context!

    def index
      @chat = nil
      @chats = ChatBackScript.ensure_threads!(Current.user)
      @breadcrumbs = [ [ t("breadcrumbs.home"), root_path ], [ t("chats.index.chats"), nil ] ]
    end

    def show
      ChatBackScript.ensure_threads!(Current.user)
      @chat = Current.user.chats.find(params[:id])
      @last_viewed_chat = @chat
      @breadcrumbs = [
        [ t("breadcrumbs.home"), root_path ],
        [ t("chats.index.chats"), prototype_chat_back_path(**direction_params) ],
        [ @chat.title, nil ]
      ]
    end

    private
      def ensure_non_production!
        raise ActionController::RoutingError, "Not Found" unless Rails.env.development? || Rails.env.test?
      end

      def sign_in_prototype_user!
        user = ChatBackScript.seed_user!
        session_record = user.sessions.order(created_at: :desc).first || user.sessions.create!
        Current.session = session_record
        cookies.signed.permanent[:session_token] = { value: session_record.id, httponly: true }
      end

      def set_prototype_context!
        @prototype_chat_back = true
        @full_page_chat_navigation = true
        @chat_back_direction = parse_direction(params[:direction])
        @show_worker_health_warning = false
        @subscribe_chat_stream = false
        @pending_release_tag = nil
      end

      def parse_direction(raw)
        raw == "labeled-back" ? "labeled-back" : "chevron"
      end

      def direction_params
        @chat_back_direction == "labeled-back" ? { direction: "labeled-back" } : {}
      end
  end
end

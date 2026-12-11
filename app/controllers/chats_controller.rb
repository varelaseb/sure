class ChatsController < ApplicationController
  include ActionView::RecordIdentifier
  include RequiresAiConsent

  before_action :set_chat, only: [ :show, :edit, :update, :destroy, :retry ]
  before_action :guard_create_ai_enabled, only: :create
  before_action :guard_retry_ai_enabled, only: :retry

  def index
    @chat = nil # override application_controller default behavior of setting @chat to last viewed chat
    @chats = Current.user.chats.order(created_at: :desc)
  end

  def show
    set_last_viewed_chat(@chat)
  end

  def new
    @chat = Current.user.chats.new(
      title: t(".default_title", timestamp: Time.current.strftime("%Y-%m-%d %H:%M"))
    )
    # "Dig in with AI" prefills the message so the user can edit it before sending.
    # Same account check as InsightsController, so a hidden insight stays hidden.
    @insight = Current.family.insights.about_shared_accounts.find_by(id: params[:insight_id]) if params[:insight_id]
  end

  def create
    @chat = Current.user.chats.start!(chat_params[:content], model: chat_params[:ai_model])
    set_last_viewed_chat(@chat)
    redirect_to chat_path(@chat, thinking: true)
  end

  def edit
    @chat_title_ctx = chat_title_context
    @chat_navigation_frame = chat_title_navigation_frame
  end

  def update
    attrs = update_chat_params
    if attrs.key?(:ai_model)
      requested_model = attrs[:ai_model].to_s.strip.presence
      if requested_model.present? && !Chat.model_supported?(requested_model)
        @chat.errors.add(:ai_model, :inclusion)
        respond_to do |format|
          format.html { redirect_back_or_to chat_path(@chat), alert: @chat.errors.full_messages.to_sentence }
          format.turbo_stream { head :unprocessable_entity }
          format.json { render json: { error: @chat.errors.full_messages.to_sentence }, status: :unprocessable_entity }
        end
        return
      end
    end

    @chat.update!(attrs)

    respond_to do |format|
      format.html { redirect_back_or_to chat_path(@chat), notice: t(".success") }
      format.turbo_stream do
        render turbo_stream: turbo_stream.replace(
          dom_id(@chat, :title),
          partial: "chats/chat_title",
          locals: {
            chat: @chat,
            ctx: chat_title_context,
            navigation_frame: chat_title_navigation_frame
          }
        )
      end
      format.json { render json: { ai_model: @chat.effective_ai_model } }
    end
  end

  def destroy
    @chat.destroy
    clear_last_viewed_chat

    redirect_to chats_path, notice: t(".notice")
  end

  def retry
    @chat.retry_last_message!
    redirect_to chat_path(@chat)
  end

  private
    def set_chat
      @chat = Current.user.chats.find(params[:id])
    end

    def set_last_viewed_chat(chat)
      Current.user.update!(last_viewed_chat: chat)
    end

    def clear_last_viewed_chat
      Current.user.update!(last_viewed_chat: nil)
    end

    def chat_params
      params.require(:chat).permit(:title, :content, :ai_model)
    end

    def update_chat_params
      params.require(:chat).permit(:title, :ai_model)
    end

    def chat_title_context
      params[:ctx].presence_in(%w[list chat]) || "list"
    end

    def chat_title_navigation_frame
      helpers.chat_frame if params[:frame] == helpers.chat_frame.to_s
    end

    def guard_create_ai_enabled
      redirect_unless_ai_enabled(chats_path)
    end

    def guard_retry_ai_enabled
      redirect_unless_ai_enabled(chat_path(@chat))
    end
end

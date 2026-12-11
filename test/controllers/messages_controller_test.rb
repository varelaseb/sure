require "test_helper"

class MessagesControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
    @chat = @user.chats.first
  end

  test "can create a message" do
    post chat_messages_url(@chat), params: { message: { content: "Hello", ai_model: "gpt-4.1" } }

    assert_redirected_to chat_path(@chat, thinking: true)
  end

  test "persists supported ai_model onto chat and applies it to user and pending assistant messages" do
    stub_request(:get, "https://gateway.example.test/v1/models")
      .to_return(
        status: 200,
        headers: { "Content-Type" => "application/json" },
        body: {
          data: [
            { id: "gemini-4-neon-high", owned_by: "antigravity" },
            { id: "gemini-4-carbon-medium", owned_by: "antigravity" }
          ]
        }.to_json
      )

    with_env_overrides(
      OPENAI_ACCESS_TOKEN: "gw-secret",
      OPENAI_URI_BASE: "https://gateway.example.test/v1",
      OPENAI_MODEL: "gemini-4-neon-high",
      ANTHROPIC_ACCESS_TOKEN: nil,
      ANTHROPIC_API_KEY: nil
    ) do
      post chat_messages_url(@chat), params: { message: { content: "What did I spend?", ai_model: "gemini-4-carbon-medium" } }

      assert_redirected_to chat_path(@chat, thinking: true)
      assert_equal "gemini-4-carbon-medium", @chat.reload.ai_model
      assert_equal "gemini-4-carbon-medium", @chat.messages.where(type: "UserMessage").ordered.last.ai_model
      assert_equal "gemini-4-carbon-medium", @chat.messages.where(type: "AssistantMessage").ordered.last.ai_model
    end
  end

  test "keeps chat's pinned ai_model when message omits ai_model and ignores unsupported models" do
    with_env_overrides(
      OPENAI_ACCESS_TOKEN: "sk-openai",
      OPENAI_URI_BASE: nil,
      OPENAI_MODEL: "gpt-4.1",
      ANTHROPIC_ACCESS_TOKEN: nil,
      ANTHROPIC_API_KEY: nil
    ) do
      @chat.update!(ai_model: "gpt-4o")

      post chat_messages_url(@chat), params: { message: { content: "Follow-up" } }
      assert_equal "gpt-4o", @chat.reload.ai_model
      assert_equal "gpt-4o", @chat.messages.where(type: "UserMessage").ordered.last.ai_model
      assert_equal "gpt-4o", @chat.messages.where(type: "AssistantMessage").ordered.last.ai_model

      post chat_messages_url(@chat), params: { message: { content: "Retired model attempt", ai_model: "claude-retired" } }
      assert_equal "gpt-4o", @chat.reload.ai_model
      assert_equal "gpt-4o", @chat.messages.where(type: "UserMessage").ordered.last.ai_model
    end
  end

  test "creates a message via turbo stream when idle without reloading the frame" do
    assert_enqueued_jobs 1, only: AssistantResponseJob do
      post chat_messages_url(@chat),
           params: { message: { content: "Hello via stream", ai_model: "gpt-4.1" } },
           as: :turbo_stream
    end

    assert_response :success
    assert_equal Mime[:turbo_stream].to_s, response.media_type

    user_message = @chat.messages.where(type: "UserMessage").ordered.last
    pending_reply = @chat.in_progress_assistant_message
    assert_equal "Hello via stream", user_message.content
    assert pending_reply.present?

    assert_select "turbo-stream[action='remove'][target='#{@chat.error_target}']"
    assert_select "turbo-stream[action='append'][target='#{@chat.messages_target}']", count: 2
    assert_includes response.body, "id=\"user_message_#{user_message.id}\""
    assert_includes response.body, "id=\"assistant_message_#{pending_reply.id}\""
  end

  test "queues a pending steering message when a reply is already in progress without starting a second job" do
    @chat.messages.create!(type: "AssistantMessage", content: "", ai_model: "gpt-4.1", status: :pending)

    assert_no_enqueued_jobs only: AssistantResponseJob do
      post chat_messages_url(@chat), params: { message: { content: "Skip transfers", ai_model: "gpt-4.1" } }
    end

    assert_redirected_to chat_path(@chat, thinking: true)
    assert_equal [ "Skip transfers" ], @chat.queued_steering_messages.pluck(:content)
  end

  test "queues a pending steering message via turbo stream and updates the Next step strip" do
    @chat.messages.create!(type: "AssistantMessage", content: "", ai_model: "gpt-4.1", status: :pending)

    assert_no_enqueued_jobs only: AssistantResponseJob do
      post chat_messages_url(@chat),
           params: { message: { content: "Skip transfers and only do March", ai_model: "gpt-4.1" } },
           as: :turbo_stream
    end

    assert_response :success
    assert_equal Mime[:turbo_stream].to_s, response.media_type
    assert_equal [ "Skip transfers and only do March" ], @chat.queued_steering_messages.pluck(:content)

    assert_select "turbo-stream[action='replace'][target='#{@chat.steer_queue_target}']", count: 1
    assert_select "turbo-stream[action='append'][target='#{@chat.messages_target}']", count: 0
    assert_includes response.body, I18n.t("chats.steer.next_step")
    assert_includes response.body, "Skip transfers and only do March"
  end

  test "returns unprocessable entity notification stream for invalid turbo stream message" do
    assert_no_difference("Message.count") do
      post chat_messages_url(@chat),
           params: { message: { content: "", ai_model: "gpt-4.1" } },
           as: :turbo_stream
    end

    assert_response :unprocessable_entity
    assert_equal Mime[:turbo_stream].to_s, response.media_type
    assert_select "turbo-stream[action='append'][target='notification-tray']"
  end

  test "redirects with alert for invalid html message" do
    assert_no_difference("Message.count") do
      post chat_messages_url(@chat), params: { message: { content: "", ai_model: "gpt-4.1" } }
    end

    assert_redirected_to chat_path(@chat)
    assert flash[:alert].present?
  end

  test "redirects to chats when message save races with chat deletion" do
    UserMessage.any_instance.stubs(:save).raises(ActiveRecord::InvalidForeignKey)

    post chat_messages_url(@chat), params: { message: { content: "Hello", ai_model: "gpt-4.1" } }

    assert_redirected_to chats_path
    assert_equal I18n.t("messages.create.chat_not_found"), flash[:alert]
  end

  test "redirects to the chat instead of creating a message if AI is disabled" do
    @user.update!(ai_enabled: false)

    assert_no_difference("Message.count") do
      post chat_messages_url(@chat), params: { message: { content: "Hello", ai_model: "gpt-4.1" } }
    end

    assert_redirected_to chat_path(@chat)
  end

  test "report_timeout fails an undelivered assistant message" do
    BackgroundJobHealth.stubs(:snapshot).returns({})
    BackgroundJobHealth.stubs(:summary).returns("")

    pending = @chat.messages.create!(type: "AssistantMessage", content: "", ai_model: "gpt-4.1", status: :pending, created_at: (sent = 5.minutes.ago), updated_at: sent)

    post report_timeout_chat_message_url(@chat, pending)

    assert_response :ok
    assert_not Message.exists?(pending.id)
    assert @chat.reload.error.present?
  end

  # A client clock running ahead of the server's reports before the server floor
  # has elapsed. The response must not be 2xx: the watchdog stops retrying a URL
  # once it sees one, so an OK here would leave the bubble spinning forever.
  test "report_timeout declines retryably when the message is still too young" do
    Chat.stubs(:undelivered_response_timeout).returns(10.minutes)

    pending = @chat.messages.create!(type: "AssistantMessage", content: "", ai_model: "gpt-4.1", status: :pending, created_at: (sent = 5.minutes.ago), updated_at: sent)

    post report_timeout_chat_message_url(@chat, pending)

    assert_response :conflict
    assert pending.reload.pending?
    assert_nil @chat.reload.error
  end

  # The same bubble must resolve once it genuinely ages past the floor, so an
  # early report costs a retry rather than stranding the message.
  test "report_timeout succeeds on a later retry once the message is old enough" do
    BackgroundJobHealth.stubs(:snapshot).returns({})
    BackgroundJobHealth.stubs(:summary).returns("")

    pending = @chat.messages.create!(type: "AssistantMessage", content: "", ai_model: "gpt-4.1", status: :pending, created_at: (sent = 5.minutes.ago), updated_at: sent)

    Chat.stubs(:undelivered_response_timeout).returns(10.minutes)
    post report_timeout_chat_message_url(@chat, pending)
    assert_response :conflict

    Chat.stubs(:undelivered_response_timeout).returns(1.minute)
    post report_timeout_chat_message_url(@chat, pending)
    assert_response :ok
    assert_not Message.exists?(pending.id)
  end

  test "report_timeout is forbidden when AI is disabled" do
    @user.update!(ai_enabled: false)

    pending = @chat.messages.create!(type: "AssistantMessage", content: "", ai_model: "gpt-4.1", status: :pending, created_at: (sent = 5.minutes.ago), updated_at: sent)

    post report_timeout_chat_message_url(@chat, pending)

    assert_response :forbidden
    assert Message.exists?(pending.id)
  end

  test "report_timeout cannot touch another user's chat" do
    other_chat = users(:family_member).chats.first
    pending = other_chat.messages.create!(type: "AssistantMessage", content: "", ai_model: "gpt-4.1", status: :pending)

    post report_timeout_chat_message_url(other_chat, pending)

    assert_response :not_found
    assert Message.exists?(pending.id)
  end
end

require "test_helper"

class ChatsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @family = families(:dylan_family)
    sign_in @user
  end

  test "gets index" do
    Usage.stubs(:capture)
    Usage.expects(:capture).with("ai_assistant_served_daily").never
    get chats_url
    assert_response :success
  end

  test "gets new chat with a localized German default title" do
    @user.update!(locale: "de")

    travel_to Time.zone.local(2026, 8, 29, 12, 34) do
      get new_chat_url

      assert_response :success
      assert_select "turbo-frame#title_chat h3", text: "Neuer Chat 2026-08-29 12:34"
    end
  end

  test "gets new chat with the existing English default title" do
    @user.update!(locale: "en")

    travel_to Time.zone.local(2026, 8, 29, 12, 34) do
      get new_chat_url

      assert_response :success
      assert_select "turbo-frame#title_chat h3", text: "New chat 2026-08-29 12:34"
    end
  end

  test "new chat prefills the Dig in with AI message for one of the family's insights" do
    insight = insights(:spending_anomaly_dining)

    assert_no_difference("Chat.count") do
      get new_chat_url(insight_id: insight.id)
    end

    assert_response :success
    assert_select "textarea[name='chat[content]'][autofocus]", text: /#{Regexp.escape(insight.title)}/
  end

  test "Dig in with AI asks a user with AI off to turn it on before anything is sent" do
    @user.update!(ai_enabled: false)

    get new_chat_url(insight_id: insights(:spending_anomaly_dining).id)

    assert_select "h3", text: I18n.t("chats.ai_consent.title")
    assert_select "textarea[name='chat[content]']", count: 0
  end

  test "new chat ignores another family's insight" do
    insight = insights(:spending_anomaly_dining)
    insight.update_columns(family_id: families(:empty).id)

    get new_chat_url(insight_id: insight.id)

    assert_response :success
    assert_select "textarea[name='chat[content]']", text: ""
  end

  # The feed hides an insight about an account not every member can see, so
  # the chat composer must not hand its text to anyone who has the id.
  test "new chat ignores an insight about an account the member cannot see" do
    insight = create_private_account_insight
    sign_in users(:family_member)

    get new_chat_url(insight_id: insight.id)

    assert_response :success
    assert_select "textarea[name='chat[content]']", text: ""
    assert_no_match "Private holds a balance", response.body
  end

  test "new chat ignores a household total computed from accounts someone can no longer open" do
    insight = families(:dylan_family).insights.create!(
      insight_type: "savings_rate_change", priority: "medium", status: "active", title: "Savings",
      body: "Stale household total", metadata: { "accounts_digest" => "an-account-set-that-changed" },
      dedup_key: "savings_rate_change:stale", generated_at: Time.current
    )

    get new_chat_url(insight_id: insight.id)

    assert_response :success
    assert_select "textarea[name='chat[content]']", text: ""
    assert_no_match "Stale household total", response.body
  end

  # Hidden from everyone, owner included, same as the feed.
  test "new chat ignores an insight about a private account for its owner too" do
    insight = create_private_account_insight

    get new_chat_url(insight_id: insight.id)

    assert_response :success
    assert_select "textarea[name='chat[content]']", text: ""
  end

  test "creates chat" do
    Usage.stubs(:capture)
    Usage.expects(:capture).with("ai_assistant_served_daily").never
    assert_difference("Chat.count") do
      post chats_url, params: { chat: { content: "Hello", ai_model: "gpt-4.1" } }
    end

    chat = Chat.order(created_at: :desc).first

    assert_redirected_to chat_path(chat, thinking: true)
    assert_equal "Hello", chat.title
    assert_equal "Hello", chat.messages.find_by!(type: "UserMessage").content
  end

  test "creates chat persisting picked non-default ai_model" do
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
      assert_difference("Chat.count") do
        post chats_url, params: { chat: { content: "Check balances", ai_model: "gemini-4-carbon-medium" } }
      end

      chat = Chat.order(created_at: :desc).first
      assert_equal "gemini-4-carbon-medium", chat.ai_model
      assert_equal "gemini-4-carbon-medium", chat.effective_ai_model
      assert_equal "gemini-4-carbon-medium", chat.messages.find_by!(type: "AssistantMessage").ai_model
    end
  end

  test "creates unpinned chat when default_model is unsuffixed on a tiered family and picker is untouched" do
    stub_request(:get, "https://gateway.example.test/v1/models")
      .to_return(
        status: 200,
        headers: { "Content-Type" => "application/json" },
        body: {
          data: [
            { id: "claude-opus-5-5", owned_by: "anthropic" },
            { id: "claude-opus-5-5-low", owned_by: "antigravity" },
            { id: "claude-opus-5-5-medium", owned_by: "antigravity" },
            { id: "claude-opus-5-5-high", owned_by: "antigravity" }
          ]
        }.to_json
      )

    with_env_overrides(
      OPENAI_ACCESS_TOKEN: "gw-secret",
      OPENAI_URI_BASE: "https://gateway.example.test/v1",
      OPENAI_MODEL: "claude-opus-5-5",
      ANTHROPIC_ACCESS_TOKEN: nil,
      ANTHROPIC_API_KEY: nil
    ) do
      get new_chat_url
      assert_response :success
      assert_select "input[type='hidden'][name='chat[ai_model]'][value='']"

      post chats_url, params: { chat: { content: "Untouched picker submit", ai_model: "" } }

      chat = Chat.order(created_at: :desc).first
      assert_nil chat.ai_model
      assert_equal "claude-opus-5-5", chat.effective_ai_model
      assert_equal "claude-opus-5-5", chat.messages.find_by!(type: "UserMessage").ai_model
    end
  end

  test "updates chat ai_model via json without full page reload and rejects unsupported models" do
    chat = chats(:one)
    stub_request(:get, "https://gateway.example.test/v1/models")
      .to_return(
        status: 200,
        headers: { "Content-Type" => "application/json" },
        body: {
          data: [
            { id: "gemini-4-neon-high", owned_by: "antigravity" },
            { id: "gemini-4-carbon-low", owned_by: "antigravity" }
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
      patch chat_url(chat), params: { chat: { ai_model: "gemini-4-carbon-low" } }, as: :json

      assert_response :success
      assert_equal "gemini-4-carbon-low", chat.reload.ai_model
      assert_equal({ "ai_model" => "gemini-4-carbon-low" }, response.parsed_body)

      patch chat_url(chat), params: { chat: { ai_model: "model-not-offered" } }, as: :json

      assert_response :unprocessable_entity
      assert_equal "gemini-4-carbon-low", chat.reload.ai_model
      assert response.parsed_body["error"].present?

      patch chat_url(chat), params: { chat: { ai_model: "" } }, as: :json

      assert_response :success
      assert_nil chat.reload.ai_model
      assert_equal({ "ai_model" => "gemini-4-neon-high" }, response.parsed_body)
    end
  end

  test "composer renders model picker for builtin assistant and hides it for external assistant" do
    chat = chats(:one)

    get chat_url(chat)
    assert_response :success
    assert_select "[data-testid='model-picker-trigger']"
    assert_select "input[type='hidden'][name='message[ai_model]']"
    assert_select "[data-controller='model-picker'][data-model-picker-update-url-value='#{chat_path(chat)}']"

    get new_chat_url
    assert_response :success
    assert_select "[data-testid='model-picker-trigger']"
    assert_select "input[type='hidden'][name='chat[ai_model]']"
    assert_select "[data-controller='model-picker'][data-model-picker-update-url-value]", count: 0

    @family.update!(assistant_type: "external")
    get chat_url(chat)
    assert_response :success
    assert_select "[data-testid='model-picker-trigger']", count: 0
  end

  test "redirects to chats index instead of creating a chat if AI is disabled" do
    @user.update!(ai_enabled: false)

    assert_no_difference("Chat.count") do
      post chats_url, params: { chat: { content: "Hello", ai_model: "gpt-4.1" } }
    end

    assert_redirected_to chats_path
  end

  test "does not create a chat for a consenting user when the assistant type is mcp_only" do
    @family.update!(assistant_type: "mcp_only")

    assert_no_difference("Chat.count") do
      post chats_url, params: { chat: { content: "Hello", ai_model: "gpt-4.1" } }
    end

    assert_redirected_to chats_path
  end

  test "index shows the AI consent screen instead of the compose form when AI is disabled" do
    @user.update!(ai_enabled: false)
    @user.chats.destroy_all

    get chats_url

    assert_response :success
    assert_select "h3", text: I18n.t("chats.ai_consent.title")
    assert_select "form textarea", count: 0
  end

  test "index shows the AI consent screen next to existing chats when AI is disabled" do
    @user.update!(ai_enabled: false)
    assert @user.chats.any?, "fixture user should have chats so the list branch renders"

    get chats_url

    assert_response :success
    # Scoped to the composer's wrapper: the layout's own consent overlay sits
    # in the desktop-only sidebar, which the mobile Assistant entry never shows.
    assert_select "div.max-w-sm h3", text: I18n.t("chats.ai_consent.title")
    assert_select "form textarea", count: 0
  end

  test "the consent screen tells a family admin, and only an admin, that it also covers the family's background AI" do
    @user.update!(ai_enabled: false)
    get new_chat_url
    assert_includes response.body, I18n.t("chats.ai_consent.family_note")

    sign_in users(:family_member)
    users(:family_member).update!(ai_enabled: false)
    get new_chat_url
    assert_not_includes response.body, I18n.t("chats.ai_consent.family_note")
  end

  test "new shows the AI consent screen instead of the compose form when AI is disabled" do
    @user.update!(ai_enabled: false)

    get new_chat_url

    assert_response :success
    assert_select "h3", text: I18n.t("chats.ai_consent.title")
    assert_select "form textarea", count: 0
  end

  test "show shows the AI consent screen instead of the compose form when AI is disabled" do
    @user.update!(ai_enabled: false)

    get chat_url(chats(:one))

    assert_response :success
    assert_select "h3", text: I18n.t("chats.ai_consent.title")
    assert_select "form textarea", count: 0
  end

  test "shows chat" do
    chat = chats(:one)
    @user.update!(last_viewed_chat: nil)

    get chat_url(chat)

    assert_response :success
    assert_equal chat, @user.reload.last_viewed_chat
  end

  test "show renders waiting steering messages in the Next step strip and not in the thread" do
    chat = chats(:one)
    chat.messages.create!(type: "AssistantMessage", content: "Working...", ai_model: "gpt-4.1", status: :pending, progress: "Looking at transactions")
    steer = chat.messages.create!(type: "UserMessage", content: "Only March please", ai_model: "gpt-4.1", status: :pending)

    get chat_url(chat)

    assert_response :success
    assert_select "##{chat.steer_queue_target} [data-testid='steer-queue']", text: /Only March please/
    assert_select "##{chat.messages_target} #user_message_#{steer.id}", count: 0
  end

  test "a summarized chat shows every message and never its summary" do
    chat = chats(:one)
    chat.update!(history_summary: "Kept summary of the oldest turns", history_summary_through: 1.minute.ago)

    get chat_url(chat)

    assert_response :success
    assert_includes response.body, messages(:chat1_user).content
    assert_includes response.body, messages(:chat1_assistant_response).content
    assert_not_includes response.body, "Kept summary of the oldest turns"
  end

  test "destroys chat" do
    assert_difference("Chat.count", -1) do
      delete chat_url(chats(:one))
    end

    assert_redirected_to chats_url
  end

  test "retries last user message" do
    last_viewed_chat = @user.chats.create!(title: "Last Viewed Chat")
    @user.update!(last_viewed_chat: last_viewed_chat)

    chat = chats(:one)
    chat.messages.destroy_all
    # UserMessage's own after_create_commit already calls ask_assistant_later
    # once (creating the pending AssistantMessage reply); clear that out so
    # the user message is the last one left for retry to act on.
    user_message = chat.messages.create!(type: "UserMessage", content: "Hello", ai_model: "gpt-4.1")
    chat.messages.where.not(id: user_message.id).destroy_all

    Chat.any_instance.expects(:ask_assistant_later).with(user_message).once

    post retry_chat_url(chat)

    assert_redirected_to chat_path(chat)
  end

  test "redirects to the chat instead of retrying if AI is disabled" do
    @user.update!(ai_enabled: false)
    chat = chats(:one)

    Chat.any_instance.expects(:ask_assistant_later).never

    post retry_chat_url(chat)

    assert_redirected_to chat_path(chat)
  end

  test "should not allow access to other user's chats" do
    other_user = users(:family_member)
    other_chat = Chat.create!(user: other_user, title: "Other User's Chat")

    get chat_url(other_chat)
    assert_response :not_found

    delete chat_url(other_chat)
    assert_response :not_found

    post retry_chat_url(other_chat)
    assert_response :not_found
  end

  test "full-page chats routes omit sidebar_chat frame, hide desktop chat sidebar, and use full-page navigation" do
    chat = chats(:one)

    get chats_url
    assert_response :success
    assert_select "turbo-frame#sidebar_chat", count: 0
    assert_select "#desktop-chrome-right", count: 0
    assert_select "#new-chat[href='#{new_chat_path}']:not([data-turbo-frame])", count: 1
    assert_select "[data-testid='chat-thread-link'][href='#{chat_path(chat)}'][data-turbo-frame='_top']", count: 1

    get chat_url(chat)
    assert_response :success
    assert_select "turbo-frame#sidebar_chat", count: 0
    assert_select "#desktop-chrome-right", count: 0
    assert_select "#chat-nav-back[href='#{chats_path}']:not([data-turbo-frame])", count: 1
    assert_select "#chat-nav-back[aria-label=?]", I18n.t("chats.chat_nav.all_chats"), count: 1
    assert_select "#chat-nav-back[data-controller='history-back'][data-action='click->history-back#back']", count: 1
    assert_select "#chat-nav-back[data-history-back-expected-path-value='#{chats_path}'][data-history-back-seed-parent-value='true']", count: 1
    assert_select "#chat-nav-back svg path[d='m15 18-6-6 6-6']", count: 1
    assert_select "#chat-nav-back svg path[d='M4 5h16']", count: 0
    assert_select "a[href='#{new_chat_path}'][data-turbo-action='replace']:not([data-turbo-frame])", count: 1

    get new_chat_url
    assert_response :success
    assert_select "meta[name='turbo-cache-control'][content='no-preview']", count: 1
    assert_select "turbo-frame#sidebar_chat", count: 0
    assert_select "#desktop-chrome-right", count: 0
    assert_select "#chat-nav-back[href='#{chats_path}'][data-history-back-seed-parent-value='true']", count: 1
    assert_select "#chat-nav-back svg path[d='m15 18-6-6 6-6']", count: 1
    assert_select "#chat-nav-back svg path[d='M4 5h16']", count: 0
    assert_select "#chat-form form[action='#{chats_path}'][data-turbo-action='replace']", count: 1
  end

  test "empty full-page chats composer advances history rather than replacing /chats" do
    @user.chats.destroy_all

    get chats_url
    assert_response :success
    assert_select "#chat-form form[action='#{chats_path}']:not([data-turbo-action='replace'])", count: 1
  end

  test "sidebar_chat turbo-frame requests keep sidebar frame navigation and menu icon" do
    chat = chats(:one)
    headers = { "Turbo-Frame" => "sidebar_chat" }

    get chats_url, headers: headers
    assert_response :success
    assert_select "turbo-frame#sidebar_chat", count: 1
    assert_select "#new-chat[data-turbo-frame='sidebar_chat']", count: 1
    assert_select "[data-testid='chat-thread-link'][data-turbo-frame='sidebar_chat']", minimum: 1
    assert_select "a[href='#{edit_chat_path(chat, ctx: "list", frame: "sidebar_chat")}'][data-turbo-frame='title_chat_#{chat.id}']", count: 1

    get chat_url(chat), headers: headers
    assert_response :success
    assert_select "turbo-frame#sidebar_chat", count: 1
    assert_select "#chat-nav-back[href='#{chats_path}'][data-turbo-frame='sidebar_chat']:not([data-controller='history-back'])", count: 1
    assert_select "#chat-nav-back svg path[d='M4 5h16']", count: 1
    assert_select "#chat-nav-back svg path[d='m15 18-6-6 6-6']", count: 0
    assert_select "a[href='#{new_chat_path}'][data-turbo-frame='sidebar_chat']:not([data-turbo-action='replace'])", count: 1

    get new_chat_url, headers: headers
    assert_response :success
    assert_select "turbo-frame#sidebar_chat", count: 1
    assert_select "#chat-nav-back[data-turbo-frame='sidebar_chat']:not([data-controller='history-back'])", count: 1
    assert_select "#chat-form form[action='#{chats_path}']:not([data-turbo-action='replace'])", count: 1
  end

  test "renaming a chat preserves sidebar frame scoping for sidebar edits and top-level scoping for full-page edits" do
    chat = chats(:one)
    title_frame_headers = { "Turbo-Frame" => "title_chat_#{chat.id}" }

    get edit_chat_url(chat, ctx: "list", frame: "sidebar_chat"), headers: title_frame_headers
    assert_response :success
    assert_select "input[type='hidden'][name='ctx'][value='list']", count: 1
    assert_select "input[type='hidden'][name='frame'][value='sidebar_chat']", count: 1

    patch chat_url(chat),
      params: { chat: { title: "Renamed in sidebar" }, ctx: "list", frame: "sidebar_chat" },
      headers: title_frame_headers,
      as: :turbo_stream
    assert_response :success
    assert_select "turbo-stream[action='replace'][target='title_chat_#{chat.id}'] template [data-testid='chat-thread-link'][data-turbo-frame='sidebar_chat'] h3",
      text: "Renamed in sidebar"

    patch chat_url(chat),
      params: { chat: { title: "Renamed full page" }, ctx: "list" },
      headers: title_frame_headers,
      as: :turbo_stream
    assert_response :success
    assert_select "turbo-stream[action='replace'][target='title_chat_#{chat.id}'] template [data-testid='chat-thread-link'][data-turbo-frame='_top'] h3",
      text: "Renamed full page"

    patch chat_url(chat),
      params: { chat: { title: "Renamed in header" }, ctx: "chat", frame: "sidebar_chat" },
      headers: title_frame_headers,
      as: :turbo_stream
    assert_response :success
    assert_select "turbo-stream[action='replace'][target='title_chat_#{chat.id}'] template h3", text: "Renamed in header"
    assert_select "turbo-stream[action='replace'][target='title_chat_#{chat.id}'] template [data-testid='chat-thread-link']", count: 0
  end

  private
    # accounts(:connected) belongs to family_admin and is not shared.
    def create_private_account_insight
      @family.insights.create!(
        insight_type: "idle_cash", priority: "low", status: "active", title: "Idle cash in Private",
        body: "Private holds a balance with no activity in the last 60 days.",
        metadata: { "account_id" => accounts(:connected).id },
        dedup_key: "idle_cash:private:2026-07", generated_at: Time.current
      )
    end
end

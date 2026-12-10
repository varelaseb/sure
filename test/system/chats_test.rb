require "application_system_test_case"

class ChatsTest < ApplicationSystemTestCase
  setup do
    @user = users(:family_admin)
    login_as(@user)
  end

  test "sidebar shows consent if ai is disabled for user" do
    @user.update!(ai_enabled: false)

    visit root_path

    within "#chat-container" do
      assert_selector "h3", text: "Enable AI Chats"
    end
  end

  # Regression test: the mobile bottom-nav "Assistant" item links straight to
  # `/chats`, which has no sidebar to gate. Before this fix that page rendered
  # the compose form unconditionally, letting a user without AI consent send
  # one message (via the unguarded ChatsController#create) before every
  # follow-up message silently 403'd.
  test "chats page shows consent instead of compose form when ai is disabled" do
    @user.update!(ai_enabled: false)
    @user.chats.destroy_all

    visit chats_path

    assert_selector "h3", text: "Enable AI Chats"
    assert_no_selector "textarea[name='chat[content]']"
    assert_no_selector "[data-action='chat#submitSampleQuestion']"
  end

  test "sidebar shows index when enabled and chats are empty" do
    with_env_overrides OPENAI_ACCESS_TOKEN: "test-token" do
      @user.update!(ai_enabled: true)
      @user.chats.destroy_all

      visit root_url

      within "#chat-container" do
        assert_selector "h1", text: "Chats"
      end
    end
  end

  test "the message box shows three lines before it scrolls" do
    with_env_overrides OPENAI_ACCESS_TOKEN: "test-token" do
      chat = @user.chats.first
      @user.update!(ai_enabled: true, last_viewed_chat: chat)

      visit root_url

      within "#chat-container" do
        input = find("#chat-form textarea")
        input.send_keys("One")
        one_line = input.evaluate_script("this.clientHeight")
        input.send_keys(:enter, "Two", :enter, "Three")
        assert_equal "hidden", input.evaluate_script("getComputedStyle(this).overflowY")
        assert_equal input.evaluate_script("this.scrollHeight"), input.evaluate_script("this.clientHeight")

        three_lines = input.evaluate_script("this.clientHeight")
        assert_operator three_lines, :>, one_line, "the box grows with its lines rather than starting at the cap"
        input.send_keys(:enter, "Four")
        assert_equal "auto", input.evaluate_script("getComputedStyle(this).overflowY")
        assert_equal three_lines, input.evaluate_script("this.clientHeight")
        assert_operator input.evaluate_script("this.scrollHeight"), :>, input.evaluate_script("this.clientHeight")
      end
    end
  end

  test "the message box sizes its three lines from its own line height" do
    with_env_overrides OPENAI_ACCESS_TOKEN: "test-token" do
      chat = @user.chats.first
      @user.update!(ai_enabled: true, last_viewed_chat: chat)

      visit root_url

      within "#chat-container" do
        input = find("#chat-form textarea")
        input.execute_script("this.style.lineHeight = '30px'")
        input.send_keys("One")
        one_line = input.evaluate_script("this.clientHeight")
        input.send_keys(:enter, "Two", :enter, "Three")
        assert_equal "hidden", input.evaluate_script("getComputedStyle(this).overflowY")
        assert_equal input.evaluate_script("this.scrollHeight"), input.evaluate_script("this.clientHeight")

        three_lines = input.evaluate_script("this.clientHeight")
        assert_operator three_lines, :>, one_line
        input.send_keys(:enter, "Four")
        assert_equal three_lines, input.evaluate_script("this.clientHeight")
        assert_operator input.evaluate_script("this.scrollHeight"), :>, input.evaluate_script("this.clientHeight")
      end
    end
  end

  test "the message box counts its own padding toward the three-line height" do
    with_env_overrides OPENAI_ACCESS_TOKEN: "test-token" do
      chat = @user.chats.first
      @user.update!(ai_enabled: true, last_viewed_chat: chat)

      visit root_url

      within "#chat-container" do
        input = find("#chat-form textarea")
        input.execute_script("this.style.paddingTop = '20px'; this.style.paddingBottom = '20px'")
        input.send_keys("One", :enter, "Two", :enter, "Three")
        assert_equal "hidden", input.evaluate_script("getComputedStyle(this).overflowY")
        assert_equal input.evaluate_script("this.scrollHeight"), input.evaluate_script("this.clientHeight")

        three_lines = input.evaluate_script("this.clientHeight")
        input.send_keys(:enter, "Four")
        assert_equal three_lines, input.evaluate_script("this.clientHeight")
        assert_operator input.evaluate_script("this.scrollHeight"), :>, input.evaluate_script("this.clientHeight")
      end
    end
  end

  test "on a computer, Enter and Shift+Enter start a new line and send nothing" do
    with_env_overrides OPENAI_ACCESS_TOKEN: "test-token" do
      chat = chats(:one)
      @user.update!(ai_enabled: true, last_viewed_chat: chat)
      Chat.any_instance.expects(:ask_assistant_later).never

      visit root_url

      within "#chat-container" do
        input = find("#chat-form textarea")
        input.send_keys("First line", :enter, "Second line", [ :shift, :enter ], "Third line")

        assert_equal "First line\nSecond line\nThird line", input.value
      end
      assert_equal 1, chat.messages.where(type: "UserMessage").count
    end
  end

  test "on a phone, the keyboard's Enter starts a new line and sends nothing" do
    with_env_overrides OPENAI_ACCESS_TOKEN: "test-token" do
      @user.update!(ai_enabled: true)
      page.driver.browser.manage.window.resize_to(390, 844)
      chat = chats(:one)
      Chat.any_instance.expects(:ask_assistant_later).never

      visit chat_path(chat)

      input = find("#chat-form textarea")
      input.send_keys("First line", :enter, "Second line")

      assert_equal "First line\nSecond line", input.value
      assert_equal 1, chat.messages.where(type: "UserMessage").count
    end
  end

  { "Cmd+Enter" => :meta, "Ctrl+Enter" => :control }.each do |keys, modifier|
    test "on a computer, #{keys} sends the composer's lines as one message" do
      with_env_overrides OPENAI_ACCESS_TOKEN: "test-token" do
        chat = chats(:one)
        @user.update!(ai_enabled: true, last_viewed_chat: chat)
        Chat.any_instance.expects(:ask_assistant_later).once

        visit root_url

        within "#chat-container" do
          find("#chat-form textarea").send_keys("First line", :enter, "Second line", [ modifier, :enter ])

          assert_text "First line"
          assert_text "Second line"
          assert_equal "", find("#chat-form textarea").value
        end
        assert_equal "First line\nSecond line", chat.messages.where(type: "UserMessage").order(:created_at).last.content
      end
    end
  end

  test "Ctrl+Enter in an empty composer sends nothing" do
    with_env_overrides OPENAI_ACCESS_TOKEN: "test-token" do
      chat = chats(:one)
      @user.update!(ai_enabled: true, last_viewed_chat: chat)
      Chat.any_instance.expects(:ask_assistant_later).once

      visit root_url

      within "#chat-container" do
        input = find("#chat-form textarea")
        input.send_keys([ :control, :enter ])
        input.send_keys("  ", [ :control, :enter ])
        input.set("Hello")
        input.send_keys([ :control, :enter ])

        assert_text "Hello"
      end
      assert_equal [ "Can you help me understand my spending habits?", "Hello" ],
        chat.messages.where(type: "UserMessage").order(:created_at).pluck(:content)
    end
  end

  test "sidebar shows last viewed chat" do
    with_env_overrides OPENAI_ACCESS_TOKEN: "test-token" do
      chat = @user.chats.first
      @user.update!(ai_enabled: true, last_viewed_chat: chat)

      visit root_url

      within "#chat-container" do
        assert_selector "h1", text: chat.title
      end
    end
  end

  test "create chat and navigate chats sidebar" do
    with_env_overrides OPENAI_ACCESS_TOKEN: "test-token" do
      @user.chats.destroy_all

      visit root_url

      Chat.any_instance.expects(:ask_assistant_later).once

      within "#chat-form" do
        fill_in "chat[content]", with: "Can you help with my finances?"
        find("button[type='submit']").click
      end

      assert_text "Can you help with my finances?"

      find("#chat-nav-back").click

      assert_selector "h1", text: "Chats"

      click_on @user.chats.reload.first.title

      assert_text "Can you help with my finances?"
    end
  end

  %w[gpt-6-sol gpt-6.1-sol].each do |model|
    test "create chat with an opted-in #{model} model" do
      with_env_overrides(
        OPENAI_ACCESS_TOKEN: "test-token",
        OPENAI_MODEL: model,
        OPENAI_URI_BASE: nil,
        ASSISTANT_TYPE: "builtin"
      ) do
        Setting.stubs(:openai_uri_base).returns(nil)
        @user.update!(ai_enabled: true)
        @user.chats.destroy_all

        visit root_url
        Chat.any_instance.expects(:ask_assistant_later).once

        within "#chat-form" do
          fill_in "chat[content]", with: "Help me understand my spending"
          find("button[type='submit']").click
        end

        assert_text "Help me understand my spending"
        chat = @user.chats.reload.first
        assert_equal model, chat.messages.where(type: "UserMessage").first.ai_model
        assert_instance_of Assistant::Builtin, Assistant.for_chat(chat)
      end
    end
  end

  test "on a phone, a link in an answer opens its page in place of the chat, and Back returns to the chat" do
    with_env_overrides OPENAI_ACCESS_TOKEN: "test-token" do
      @user.update!(ai_enabled: true)
      page.driver.browser.manage.window.resize_to(390, 844)
      chat = chats(:one)
      month_start = Date.current.beginning_of_month
      url = Assistant::PageLink.page("transactions", q: { start_date: month_start.iso8601, end_date: month_start.end_of_month.iso8601 })
      messages(:chat1_assistant_response).update!(content: "Here are [this month's transactions](#{url}).")

      visit chat_path(chat)
      click_link "this month's transactions"

      assert_current_path %r{\A/transactions\?}
      assert_equal 1, page.windows.size
      assert_equal month_start.iso8601, Rack::Utils.parse_nested_query(URI(page.current_url).query).dig("q", "start_date")

      page.go_back

      assert_current_path chat_path(chat)
      assert_link "this month's transactions"
    end
  end
end

require "application_system_test_case"

class ChatsTest < ApplicationSystemTestCase
  include ProviderTestHelper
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

  test "live reply status progresses through thinking summary, tool steps, written words, and clears when complete" do
    with_env_overrides OPENAI_ACCESS_TOKEN: "test-token" do
      chat = chats(:one)
      @user.update!(ai_enabled: true, last_viewed_chat: chat)
      user_message = chat.messages.where(type: "UserMessage").first
      rule = @user.family.rules.create!(
        resource_type: "transaction",
        name: "Rappi",
        active: false,
        actions_attributes: [ { action_type: "set_transaction_name", value: "Rappi" } ]
      )
      pending = chat.messages.create!(
        type: "AssistantMessage",
        content: "",
        ai_model: "claude-sonnet-4-6",
        status: :pending
      )

      visit root_url

      reply_selector = "#assistant_message_#{pending.id}"
      within "#chat-container" do
        assert_selector "turbo-cable-stream-source[connected]", visible: :all
        assert_no_text(/Not financial advice|informational only/i)
        assert_no_selector "#chat-form p"
        assert_selector "#{reply_selector} [data-testid='assistant-status'][role='status'][aria-live='polite']", text: I18n.t("chats.thinking")
      end

      reached = Queue.new
      proceed = Queue.new
      pause = ->(stage) do
        reached << stage
        proceed.pop(timeout: 15)
      end

      create_req = Provider::LlmConcept::ChatFunctionRequest.new(
        id: "call_1", call_id: "call_1", function_name: "create_rule",
        function_args: { name: "Rappi", conditions: [], actions: [] }.to_json
      )
      apply_req = Provider::LlmConcept::ChatFunctionRequest.new(
        id: "call_2", call_id: "call_2", function_name: "apply_rule",
        function_args: { rule_id: rule.id, preview_token: "tok" }.to_json
      )
      round1 = Provider::LlmConcept::ChatResponse.new(
        id: "resp_1", model: "claude-sonnet-4-6", messages: [], function_requests: [ create_req ]
      )
      round2 = Provider::LlmConcept::ChatResponse.new(
        id: "resp_2", model: "claude-sonnet-4-6",
        messages: [ Provider::LlmConcept::ChatMessage.new(id: "m1", output_text: "Previews look clean.") ],
        function_requests: [ apply_req ]
      )
      round3 = Provider::LlmConcept::ChatResponse.new(
        id: "resp_3", model: "claude-sonnet-4-6",
        messages: [ Provider::LlmConcept::ChatMessage.new(id: "m2", output_text: "All Rappi transactions are now categorized.") ],
        function_requests: []
      )

      provider = mock
      provider.stubs(:supports_responses_endpoint?).returns(true)
      round = 0
      provider.stubs(:chat_response).with do |_prompt, **kwargs|
        round += 1
        streamer = kwargs[:streamer]
        if round == 1
          streamer.call(Provider::LlmConcept::ChatStreamChunk.new(type: "thinking_summary_part", data: nil, usage: nil))
          streamer.call(Provider::LlmConcept::ChatStreamChunk.new(type: "thinking_summary", data: "**Checking which merchants already have rules**\n", usage: nil))
          pause.call(:thinking_summary)
        elsif round == 2
          streamer.call(Provider::LlmConcept::ChatStreamChunk.new(type: "output_text", data: "Previews look clean.", usage: nil))
          pause.call(:writing)
        else
          streamer.call(Provider::LlmConcept::ChatStreamChunk.new(type: "output_text", data: "All Rappi transactions are now categorized.", usage: nil))
        end
        true
      end.returns(
        provider_success_response(round1),
        provider_success_response(round2),
        provider_success_response(round3)
      )

      Assistant::Function::CreateRule.any_instance.stubs(:call).with do |_params|
        pause.call(:create_rule)
        true
      end.returns({ success: true })
      Assistant::Function::ApplyRule.any_instance.stubs(:call).with do |_params|
        pause.call(:apply_rule)
        true
      end.returns({ success: true })
      Chat.stubs(:default_model).returns("claude-sonnet-4-6")

      builtin = Assistant::Builtin.new(
        chat,
        instructions: "test",
        functions: [ Assistant::Function::CreateRule, Assistant::Function::ApplyRule ]
      )
      builtin.stubs(:get_model_provider).with("claude-sonnet-4-6").returns(provider)

      worker = Thread.new { builtin.respond_to(user_message, assistant_message: pending) }

      begin
        within "#chat-container" do
          assert_equal :thinking_summary, reached.pop(timeout: 15)
          assert_selector "#{reply_selector} [data-testid='assistant-status']", text: "Checking which merchants already have rules"
          proceed << :go

          assert_equal :create_rule, reached.pop(timeout: 15)
          assert_selector "#{reply_selector} [data-testid='assistant-status']", text: /Creating a rule.*Rappi/i
          create_status = find("#{reply_selector} [data-testid='assistant-status']").text
          assert_not_includes create_status, "create_rule"
          assert_not_includes create_status, rule.id
          proceed << :go

          assert_equal :writing, reached.pop(timeout: 15)
          assert_selector "#{reply_selector} [data-testid='assistant-reply-words']", text: "Previews look clean."
          assert_selector "#{reply_selector} [data-testid='assistant-status']", text: I18n.t("chats.writing")
          proceed << :go

          assert_equal :apply_rule, reached.pop(timeout: 15)
          assert_selector "#{reply_selector} [data-testid='assistant-status']", text: /Applying.*Rappi/i
          apply_status = find("#{reply_selector} [data-testid='assistant-status']").text
          assert_not_includes apply_status, "apply_rule"
          assert_not_includes apply_status, rule.id
          words_rect = find("#{reply_selector} [data-testid='assistant-reply-words']").evaluate_script("this.getBoundingClientRect().toJSON()")
          status_rect = find("#{reply_selector} [data-testid='assistant-status']").evaluate_script("this.getBoundingClientRect().toJSON()")
          assert_operator status_rect["top"], :>=, words_rect["bottom"] - 1
          proceed << :go

          assert_no_selector "#{reply_selector} [data-testid='assistant-status']"
          assert_selector "#{reply_selector} [data-testid='assistant-reply-words']", text: "Previews look clean."
          assert_selector "#{reply_selector} [data-testid='assistant-reply-words']", text: "All Rappi transactions are now categorized."
          assert_no_text "Checking which merchants already have rules"
        end
      ensure
        5.times { proceed << :go }
        worker.join(15)
      end
    end
  end

  test "reopening a chat mid-reply shows the persisted current step below written words" do
    with_env_overrides OPENAI_ACCESS_TOKEN: "test-token" do
      @user.update!(ai_enabled: true)
      page.driver.browser.manage.window.resize_to(390, 844)
      chat = chats(:one)
      chat.messages.create!(
        type: "AssistantMessage",
        content: "Previews look clean.",
        ai_model: "claude-sonnet-4-6",
        status: :pending,
        progress: "Creating a rule for Rappi"
      )

      visit root_path
      visit chat_path(chat)

      assert_selector "[data-testid='assistant-reply-words']", text: "Previews look clean."
      assert_selector "[data-testid='assistant-status']", text: "Creating a rule for Rappi"
    end
  end

  test "a failed reply clears the status line and shows the chat error" do
    with_env_overrides OPENAI_ACCESS_TOKEN: "test-token" do
      chat = chats(:one)
      @user.update!(ai_enabled: true, last_viewed_chat: chat)
      user_message = chat.messages.where(type: "UserMessage").first
      pending = chat.messages.create!(
        type: "AssistantMessage",
        content: "",
        ai_model: "claude-sonnet-4-6",
        status: :pending,
        progress: "Creating a rule for Rappi"
      )

      visit root_url
      reply_selector = "#assistant_message_#{pending.id}"
      within "#chat-container" do
        assert_selector "turbo-cable-stream-source[connected]", visible: :all
        assert_selector "#{reply_selector} [data-testid='assistant-status']", text: "Creating a rule for Rappi"
      end

      provider = mock
      provider.stubs(:supports_responses_endpoint?).returns(true)
      provider.stubs(:chat_response).with do |_prompt, **kwargs|
        kwargs[:streamer].call(Provider::LlmConcept::ChatStreamChunk.new(type: "output_text", data: "Partial answer", usage: nil))
        true
      end.returns(provider_error_response(StandardError.new("provider timeout")))

      Chat.stubs(:default_model).returns("claude-sonnet-4-6")
      builtin = Assistant::Builtin.new(chat, instructions: "test", functions: [])
      builtin.stubs(:get_model_provider).with("claude-sonnet-4-6").returns(provider)

      builtin.respond_to(user_message, assistant_message: pending)

      within "#chat-container" do
        assert_no_selector "#{reply_selector} [data-testid='assistant-status']"
        assert_selector "#{reply_selector} [data-testid='assistant-reply-words']", text: "Partial answer"
        assert_selector "##{chat.error_target}"
      end
    end
  end

  test "desktop composer model picker shows grouped families, updates effort, and persists across reload" do
    with_gateway_model_picker do
      page.driver.browser.manage.window.resize_to(1440, 900)
      chat = chats(:one)
      @user.update!(ai_enabled: true, last_viewed_chat: chat)

      visit root_url

      within "#chat-container" do
        assert_selector "[data-testid='model-picker-trigger']", text: "Gemini 4 Neon · High"
        find("[data-testid='model-picker-trigger']").click

        within "[data-testid='model-picker-popover']" do
          assert_selector "[role='group'][aria-label='Antigravity']"
          assert_selector "[role='group'][aria-label='Anthropic']"
          assert_selector "[role='group'][aria-label='OpenAI']"
          assert_selector "[data-testid='model-family-gemini-4-neon']", text: "Gemini 4 Neon"
          assert_selector "[data-testid='model-family-gemini-4-carbon']", text: "Gemini 4 Carbon"
          assert_selector "[data-testid='model-family-claude-opus-5-5']", text: "Claude Opus 5.5"
          assert_selector "[data-testid='model-family-gpt-6-2-astra']", text: "GPT-6.2 Astra"
          assert_no_text "gemini-4-neon-high"
          assert_no_text "gemini-3-pro-image"
          assert_no_text "Gemini 3 Pro Image"

          find("[data-testid='model-family-gemini-4-carbon']").click

          within "[data-testid='model-picker-effort']" do
            assert_selector "[data-testid='model-effort-high'][aria-pressed='true']"
            assert_no_selector "[data-testid='model-effort-xhigh']", visible: true
            find("[data-testid='model-effort-medium']").click
            assert_selector "[data-testid='model-effort-medium'][aria-pressed='true']"
          end
        end

        assert_selector "[data-testid='model-picker-trigger']", text: "Gemini 4 Carbon · Medium"
      end

      wait_until { chat.reload.ai_model == "gemini-4-carbon-medium" }
      assert_equal "gemini-4-carbon-medium", chat.reload.ai_model

      visit root_url

      within "#chat-container" do
        assert_selector "[data-testid='model-picker-trigger']", text: "Gemini 4 Carbon · Medium"
      end
    end
  end

  test "starting a new chat shows the instance default model rather than another thread's pinned choice" do
    with_gateway_model_picker do
      pinned_chat = chats(:one)
      pinned_chat.update!(ai_model: "gemini-4-carbon-medium")
      @user.update!(ai_enabled: true, last_viewed_chat: pinned_chat)

      visit root_url

      within "#chat-container" do
        assert_selector "[data-testid='model-picker-trigger']", text: "Gemini 4 Carbon · Medium"
        find("#chat-nav-back").click
        find("#new-chat").click

        assert_selector "[data-testid='model-picker-trigger']", text: "Gemini 4 Neon · High"
        assert_equal "", find("input[name='chat[ai_model]']", visible: :all).value
      end
    end
  end

  test "on a phone, the model picker fits without horizontal overflow and updates the composer trigger" do
    with_gateway_model_picker do
      @user.update!(ai_enabled: true)
      page.driver.browser.manage.window.resize_to(390, 844)
      chat = chats(:one)

      visit chat_path(chat)

      assert_selector "[data-testid='model-picker-trigger']", text: "Gemini 4 Neon · High"
      find("[data-testid='model-picker-trigger']").click
      assert_selector "[data-testid='model-picker-popover']", visible: true

      assert_not page.evaluate_script("document.documentElement.scrollWidth > window.innerWidth"),
        "expected no horizontal overflow on 390px phone viewport"

      bounds = page.evaluate_script(<<~JS)
        (() => {
          const popover = document.querySelector("[data-testid='model-picker-popover']").getBoundingClientRect();
          const firstHeading = document.querySelector("[data-testid='model-picker-popover'] [role='group'] > div").getBoundingClientRect();
          return {
            viewportWidth: window.innerWidth,
            viewportHeight: window.innerHeight,
            popover: { top: popover.top, bottom: popover.bottom, left: popover.left, right: popover.right },
            firstHeading: { top: firstHeading.top, bottom: firstHeading.bottom, left: firstHeading.left, right: firstHeading.right }
          };
        })()
      JS

      %w[popover firstHeading].each do |key|
        rect = bounds[key]
        assert_operator rect["top"], :>=, 0, "expected #{key} top (#{rect['top']}) >= 0"
        assert_operator rect["bottom"], :<=, bounds["viewportHeight"], "expected #{key} bottom (#{rect['bottom']}) <= #{bounds['viewportHeight']}"
        assert_operator rect["left"], :>=, 0, "expected #{key} left (#{rect['left']}) >= 0"
        assert_operator rect["right"], :<=, bounds["viewportWidth"], "expected #{key} right (#{rect['right']}) <= #{bounds['viewportWidth']}"
      end

      find("[data-testid='model-family-gemini-4-carbon']").click
      find("[data-testid='model-effort-medium']").click
      find("[data-testid='model-picker-trigger']").click

      assert_no_selector "[data-testid='model-picker-popover']", visible: true
      assert_selector "[data-testid='model-picker-trigger']", text: "Gemini 4 Carbon · Medium"

      wait_until { chat.reload.ai_model == "gemini-4-carbon-medium" }
      Chat.any_instance.expects(:ask_assistant_later).once

      within "#chat-form" do
        fill_in "message[content]", with: "Quick mobile check"
        find("button[type='submit']").click
      end

      assert_text "Quick mobile check"
      assert_equal "gemini-4-carbon-medium", chat.messages.where(type: "UserMessage").order(:created_at).last.ai_model
    end
  end

  test "composer falls back to the instance default model and submits cleanly when discovery fails" do
    with_gateway_model_picker(status: 503) do
      @user.update!(ai_enabled: true)
      @user.chats.destroy_all

      visit root_url
      Chat.any_instance.expects(:ask_assistant_later).once

      within "#chat-container" do
        assert_selector "[data-testid='model-picker-trigger']", text: "Gemini 4 Neon · High"

        within "#chat-form" do
          fill_in "chat[content]", with: "Can I afford dinner out?"
          find("button[type='submit']").click
        end

        assert_text "Can I afford dinner out?"
      end

      created_chat = @user.chats.reload.first
      assert_equal "gemini-4-neon-high", created_chat.effective_ai_model
      assert_equal "gemini-4-neon-high", created_chat.messages.where(type: "UserMessage").first.ai_model
    end
  end

  test "desktop sidebar mid-reply steer queues in Next step strip, enters thread once below prior words, and finishes cleanly" do
    with_env_overrides OPENAI_ACCESS_TOKEN: "test-token" do
      page.driver.browser.manage.window.resize_to(1440, 900)
      chat = chats(:one)
      @user.update!(ai_enabled: true, last_viewed_chat: chat)
      user_message = chat.messages.where(type: "UserMessage").first
      pending = chat.messages.create!(
        type: "AssistantMessage",
        content: "",
        ai_model: "claude-sonnet-4-6",
        status: :pending
      )

      visit root_url
      within "#chat-container" do
        assert_selector "turbo-cable-stream-source[connected]", visible: :all
        assert_selector "#assistant_message_#{pending.id} [data-testid='assistant-status']"
      end

      reached = Queue.new
      proceed = Queue.new
      pause = ->(stage) do
        reached << stage
        proceed.pop(timeout: 15)
      end

      create_req = Provider::LlmConcept::ChatFunctionRequest.new(
        id: "call_1", call_id: "call_1", function_name: "create_rule",
        function_args: { name: "Rappi", conditions: [], actions: [] }.to_json
      )
      round1 = Provider::LlmConcept::ChatResponse.new(
        id: "resp_1", model: "claude-sonnet-4-6",
        messages: [ Provider::LlmConcept::ChatMessage.new(id: "m1", output_text: "Starting through your uncategorized transactions.") ],
        function_requests: [ create_req ]
      )
      round2 = Provider::LlmConcept::ChatResponse.new(
        id: "resp_2", model: "claude-sonnet-4-6",
        messages: [ Provider::LlmConcept::ChatMessage.new(id: "m2", output_text: "Categorized March transactions and skipped transfers.") ],
        function_requests: []
      )

      provider = mock
      provider.stubs(:supports_responses_endpoint?).returns(true)
      round = 0
      provider.stubs(:chat_response).with do |_prompt, **kwargs|
        round += 1
        streamer = kwargs[:streamer]
        if round == 1
          streamer.call(Provider::LlmConcept::ChatStreamChunk.new(type: "output_text", data: "Starting through your uncategorized transactions.", usage: nil))
        else
          streamer.call(Provider::LlmConcept::ChatStreamChunk.new(type: "thinking_summary_part", data: nil, usage: nil))
          streamer.call(Provider::LlmConcept::ChatStreamChunk.new(type: "thinking_summary", data: "**Focusing on March and skipping transfers**\n", usage: nil))
          pause.call(:after_steer_taken)
          streamer.call(Provider::LlmConcept::ChatStreamChunk.new(type: "output_text", data: "Categorized March transactions and skipped transfers.", usage: nil))
        end
        true
      end.returns(
        provider_success_response(round1),
        provider_success_response(round2)
      )

      Assistant::Function::CreateRule.any_instance.stubs(:call).with do |_params|
        pause.call(:mid_tool)
        true
      end.returns({ success: true })
      Chat.stubs(:default_model).returns("claude-sonnet-4-6")

      builtin = Assistant::Builtin.new(
        chat,
        instructions: "test",
        functions: [ Assistant::Function::CreateRule ]
      )
      builtin.stubs(:get_model_provider).with("claude-sonnet-4-6").returns(provider)

      worker = Thread.new { builtin.respond_to(user_message, assistant_message: pending) }

      begin
        assert_equal :mid_tool, reached.pop(timeout: 15)

        initial_chat_count = Chat.count
        within "#chat-container" do
          assert_selector "#assistant_message_#{pending.id} [data-testid='assistant-reply-words']", text: "Starting through your uncategorized transactions."
          assert_selector "[data-testid='assistant-status']", count: 1

          find("[data-testid='chat-composer-input']").set("Skip transfers and only do March")
          find("[data-testid='chat-composer-submit']").click

          assert_selector "[data-testid='steer-queue']", text: "Skip transfers and only do March"
          assert_selector "[data-testid='steer-queue']", text: I18n.t("chats.steer.next_step")
          assert_equal "", find("[data-testid='chat-composer-input']").value
          assert_no_selector "[data-testid='chat-messages']", text: "Skip transfers and only do March"
        end
        assert_equal initial_chat_count, Chat.count

        steer_message = chat.queued_steering_messages.last
        assert_not_nil steer_message

        proceed << :go
        assert_equal :after_steer_taken, reached.pop(timeout: 15)

        within "#chat-container" do
          assert_no_selector "[data-testid='steer-queue']"
          assert_selector "#user_message_#{steer_message.id}", text: "Skip transfers and only do March", count: 1
          assert_selector "[data-testid='assistant-status']", text: "Focusing on March and skipping transfers", count: 1

          prior_rect = find("#assistant_message_#{pending.id} [data-testid='assistant-reply-words']").evaluate_script("this.getBoundingClientRect().toJSON()")
          steer_rect = find("#user_message_#{steer_message.id}").evaluate_script("this.getBoundingClientRect().toJSON()")
          status_rect = find("[data-testid='assistant-status']").evaluate_script("this.getBoundingClientRect().toJSON()")
          assert_operator steer_rect["top"], :>=, prior_rect["bottom"] - 1
          assert_operator status_rect["top"], :>=, steer_rect["bottom"] - 1
        end

        proceed << :go

        within "#chat-container" do
          assert_no_selector "[data-testid='assistant-status']"
          assert_selector "#user_message_#{steer_message.id}", text: "Skip transfers and only do March", count: 1
          assert_selector "[data-testid='assistant-reply-words']", text: "Starting through your uncategorized transactions."
          assert_selector "[data-testid='assistant-reply-words']", text: "Categorized March transactions and skipped transfers."
        end
        assert_equal initial_chat_count, Chat.count
      ensure
        3.times { proceed << :go }
        worker.join(15)
      end
    end
  end

  test "phone mid-reply steer while thinking leaves no empty assistant bubble above the follow-up" do
    with_env_overrides OPENAI_ACCESS_TOKEN: "test-token" do
      @user.update!(ai_enabled: true)
      page.driver.browser.manage.window.resize_to(390, 844)
      chat = chats(:one)
      user_message = chat.messages.where(type: "UserMessage").first
      pending = chat.messages.create!(
        type: "AssistantMessage",
        content: "",
        ai_model: "claude-sonnet-4-6",
        status: :pending
      )

      visit chat_path(chat)
      assert_selector "turbo-cable-stream-source[connected]", visible: :all
      assert_selector "#assistant_message_#{pending.id} [data-testid='assistant-status']"

      reached = Queue.new
      proceed = Queue.new
      pause = ->(stage) do
        reached << stage
        proceed.pop(timeout: 15)
      end

      create_req = Provider::LlmConcept::ChatFunctionRequest.new(
        id: "call_1", call_id: "call_1", function_name: "create_rule",
        function_args: { name: "Dining", conditions: [], actions: [] }.to_json
      )
      round1 = Provider::LlmConcept::ChatResponse.new(
        id: "resp_1", model: "claude-sonnet-4-6", messages: [], function_requests: [ create_req ]
      )
      round2 = Provider::LlmConcept::ChatResponse.new(
        id: "resp_2", model: "claude-sonnet-4-6",
        messages: [ Provider::LlmConcept::ChatMessage.new(id: "m2", output_text: "You spent $240 on dining this month.") ],
        function_requests: []
      )

      provider = mock
      provider.stubs(:supports_responses_endpoint?).returns(true)
      round = 0
      provider.stubs(:chat_response).with do |_prompt, **kwargs|
        round += 1
        streamer = kwargs[:streamer]
        if round == 1
          streamer.call(Provider::LlmConcept::ChatStreamChunk.new(type: "thinking_summary_part", data: nil, usage: nil))
          streamer.call(Provider::LlmConcept::ChatStreamChunk.new(type: "thinking_summary", data: "**Checking your spending categories**\n", usage: nil))
        else
          streamer.call(Provider::LlmConcept::ChatStreamChunk.new(type: "thinking_summary_part", data: nil, usage: nil))
          streamer.call(Provider::LlmConcept::ChatStreamChunk.new(type: "thinking_summary", data: "**Filtering dining transactions this month**\n", usage: nil))
          pause.call(:after_steer_taken)
          streamer.call(Provider::LlmConcept::ChatStreamChunk.new(type: "output_text", data: "You spent $240 on dining this month.", usage: nil))
        end
        true
      end.returns(
        provider_success_response(round1),
        provider_success_response(round2)
      )

      Assistant::Function::CreateRule.any_instance.stubs(:call).with do |_params|
        pause.call(:mid_step_no_words)
        true
      end.returns({ success: true })
      Chat.stubs(:default_model).returns("claude-sonnet-4-6")

      builtin = Assistant::Builtin.new(
        chat,
        instructions: "test",
        functions: [ Assistant::Function::CreateRule ]
      )
      builtin.stubs(:get_model_provider).with("claude-sonnet-4-6").returns(provider)

      worker = Thread.new { builtin.respond_to(user_message, assistant_message: pending) }

      begin
        assert_equal :mid_step_no_words, reached.pop(timeout: 15)

        initial_chat_count = Chat.count
        find("[data-testid='chat-composer-input']").set("Only check dining this month")
        find("[data-testid='chat-composer-submit']").click

        assert_selector "[data-testid='steer-queue']", text: "Only check dining this month"
        assert_equal "", find("[data-testid='chat-composer-input']").value
        assert_equal initial_chat_count, Chat.count

        steer_message = chat.queued_steering_messages.last
        assert_not_nil steer_message

        proceed << :go
        assert_equal :after_steer_taken, reached.pop(timeout: 15)

        assert_no_selector "[data-testid='steer-queue']"
        assert_selector "#user_message_#{steer_message.id}", text: "Only check dining this month", count: 1
        assert_selector "[data-testid='assistant-status']", text: "Filtering dining transactions this month", count: 1

        # Verify no empty assistant bubble sits above the steering message and the pending reply sits below it.
        ordered_ids = page.evaluate_script(<<~JS)
          Array.from(document.querySelectorAll("[data-testid='chat-messages'] > [id]")).map((el) => ({
            id: el.id,
            hasContent: (el.querySelector(".prose--ai-chat")?.textContent?.trim()?.length || 0) > 0,
            hasStatus: !!el.querySelector("[data-testid='assistant-status']")
          }))
        JS
        steer_index = ordered_ids.index { |entry| entry["id"] == "user_message_#{steer_message.id}" }
        pending_index = ordered_ids.index { |entry| entry["id"] == "assistant_message_#{pending.id}" }
        assert_not_nil steer_index
        assert_not_nil pending_index
        assert_operator pending_index, :>, steer_index
        ordered_ids[0...steer_index].each do |entry|
          next unless entry["id"].start_with?("assistant_message_")

          assert entry["hasContent"], "expected no empty assistant bubble above steer, found #{entry.inspect}"
        end

        proceed << :go

        assert_no_selector "[data-testid='assistant-status']"
        assert_selector "#assistant_message_#{pending.id} [data-testid='assistant-reply-words']", text: "You spent $240 on dining this month."
        assert_selector "#user_message_#{steer_message.id}", count: 1
        assert_equal initial_chat_count, Chat.count
      ensure
        3.times { proceed << :go }
        worker.join(15)
      end
    end
  end

  test "reopening a chat after sending a mid-reply steer preserves the Next step strip and status line" do
    with_env_overrides OPENAI_ACCESS_TOKEN: "test-token" do
      @user.update!(ai_enabled: true)
      page.driver.browser.manage.window.resize_to(390, 844)
      chat = chats(:one)
      chat.messages.create!(
        type: "AssistantMessage",
        content: "Previews look clean.",
        ai_model: "claude-sonnet-4-6",
        status: :pending,
        progress: "Creating a rule for Rappi"
      )

      visit chat_path(chat)
      assert_selector "turbo-cable-stream-source[connected]", visible: :all

      find("[data-testid='chat-composer-input']").set("Skip transfers")
      find("[data-testid='chat-composer-submit']").click
      assert_selector "[data-testid='steer-queue']", text: "Skip transfers"

      visit root_path
      visit chat_path(chat)

      assert_selector "[data-testid='steer-queue']", text: "Skip transfers"
      assert_selector "[data-testid='assistant-status']", text: "Creating a rule for Rappi"
      assert_no_selector "[data-testid='chat-messages']", text: "Skip transfers"
    end
  end

  test "duplicate append turbo streams for the same user message render it only once" do
    with_env_overrides OPENAI_ACCESS_TOKEN: "test-token" do
      page.driver.browser.manage.window.resize_to(1440, 900)
      chat = chats(:one)
      @user.update!(ai_enabled: true, last_viewed_chat: chat)
      Chat.any_instance.expects(:ask_assistant_later).once

      visit root_url
      within "#chat-container" do
        assert_selector "turbo-cable-stream-source[connected]", visible: :all

        find("[data-testid='chat-composer-input']").set("Render once only")
        find("[data-testid='chat-composer-submit']").click

        assert_selector "[data-testid='chat-messages']", text: "Render once only"
      end

      user_message = chat.messages.where(type: "UserMessage").ordered.last
      assert_equal "Render once only", user_message.content

      duplicate_stream = <<~HTML
        <turbo-stream action="append" target="#{chat.messages_target}">
          <template>
            <div id="user_message_#{user_message.id}" class="bg-surface-inset px-3 py-2 rounded-lg max-w-[85%] w-fit ml-auto mb-6">
              <div class="prose prose--ai-chat"><p>Render once only</p></div>
            </div>
          </template>
        </turbo-stream>
      HTML

      page.execute_script(<<~JS, duplicate_stream)
        Turbo.renderStreamMessage(arguments[0]);
        Turbo.renderStreamMessage(arguments[0]);
      JS

      # Wait two animation frames so both queued Turbo stream renders have executed.
      page.evaluate_async_script("const done = arguments[0]; requestAnimationFrame(() => requestAnimationFrame(done));")

      within "#chat-container" do
        assert_selector "#user_message_#{user_message.id}", count: 1
      end
    end
  end

  test "rapid double submit on a new chat creates only one chat" do
    with_env_overrides OPENAI_ACCESS_TOKEN: "test-token" do
      page.driver.browser.manage.window.resize_to(1440, 900)
      @user.update!(ai_enabled: true)
      @user.chats.destroy_all
      Chat.any_instance.expects(:ask_assistant_later).once

      visit root_url
      within "#chat-container" do
        find("[data-testid='chat-composer-input']").set("Only open one chat")
        page.execute_script(<<~JS)
          const form = document.querySelector("#chat-container form");
          form.requestSubmit();
          form.requestSubmit();
        JS

        assert_selector "[data-testid='chat-messages']", text: "Only open one chat"
      end

      assert_equal 1, @user.chats.reload.count
    end
  end

  private
    def gateway_catalog_models
      [
        { "id" => "gemini-4-neon-low", "owned_by" => "antigravity" },
        { "id" => "gemini-4-neon-medium", "owned_by" => "antigravity" },
        { "id" => "gemini-4-neon-high", "owned_by" => "antigravity" },
        { "id" => "gemini-4-neon-xhigh", "owned_by" => "antigravity" },
        { "id" => "gemini-4-carbon-low", "owned_by" => "antigravity" },
        { "id" => "gemini-4-carbon-medium", "owned_by" => "antigravity" },
        { "id" => "gemini-4-carbon-high", "owned_by" => "antigravity" },
        { "id" => "gemini-3-flash", "owned_by" => "antigravity" },
        { "id" => "gemini-3-pro-image", "owned_by" => "antigravity" },
        { "id" => "claude-opus-5-5-low", "owned_by" => "antigravity" },
        { "id" => "claude-opus-5-5-medium", "owned_by" => "antigravity" },
        { "id" => "claude-opus-5-5-high", "owned_by" => "antigravity" },
        { "id" => "gpt-6.2-astra", "owned_by" => "openai" }
      ]
    end

    def with_gateway_model_picker(models: gateway_catalog_models, default_model: "gemini-4-neon-high", status: 200)
      stub = stub_request(:get, "https://gateway.example.test/v1/models")
      if status == 200
        stub.to_return(
          status: 200,
          headers: { "Content-Type" => "application/json" },
          body: { data: models }.to_json
        )
      else
        stub.to_return(status: status, body: "unavailable")
      end

      with_env_overrides(
        OPENAI_ACCESS_TOKEN: "gw-secret",
        OPENAI_URI_BASE: "https://gateway.example.test/v1",
        OPENAI_MODEL: default_model,
        ANTHROPIC_ACCESS_TOKEN: nil,
        ANTHROPIC_API_KEY: nil,
        ASSISTANT_TYPE: "builtin"
      ) do
        yield
      end
    end
end

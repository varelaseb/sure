require "application_system_test_case"

# Phone back navigation from an open or new chat returns to the threads list,
# never straight to Home, while desktop sidebar thread switches stay inside
# their own frame (docs/specs/navigation.spec.html#chat-back).
class ChatBackTest < ApplicationSystemTestCase
  PHONE_BAR = "nav[aria-label='Main'][data-viewport-target=bottomNav]".freeze

  setup do
    @user = users(:family_admin)
    @user.update!(
      ai_enabled: true,
      preferences: (@user.preferences || {}).merge("preview_features_enabled" => true)
    )
    login_as(@user)
  end

  teardown do
    page.driver.browser.manage.window.resize_to(1400, 1400)
  end

  # acceptance-chat-back-header, acceptance-chat-back-swipe, acceptance-chat-back-second
  test "phone swipe back from an open chat lands on threads list, then Home, with chevron back header" do
    page.driver.browser.manage.window.resize_to(390, 844)
    chat = chats(:one)

    visit root_path
    assert_selector "#{PHONE_BAR} a[href='#{root_path}'][aria-current='page']"

    within(PHONE_BAR) { click_link "Assistant" }
    assert_current_path chats_path
    assert_selector "[data-testid='chat-threads-list']"
    assert_selector "#{PHONE_BAR} a[href='#{chats_path}'][aria-current='page']"

    find("[data-testid='chat-thread-link'][href='#{chat_path(chat)}']").click
    assert_current_path chat_path(chat)
    assert_selector "[data-testid='chat-conversation']"
    assert_no_selector "turbo-frame#sidebar_chat", visible: :all

    back_control = find("#chat-nav-back")
    assert_equal I18n.t("chats.chat_nav.all_chats"), back_control["aria-label"]
    assert_selector "#chat-nav-back svg path[d='m15 18-6-6 6-6']"
    assert_no_selector "#chat-nav-back svg path[d='M4 5h16']"
    rect = back_control.evaluate_script("this.getBoundingClientRect().toJSON()")
    assert_operator rect["width"], :>=, 44
    assert_operator rect["height"], :>=, 44

    page.go_back
    assert_current_path chats_path
    assert_selector "[data-testid='chat-threads-list']"
    assert_text chat.title
    assert_selector "#{PHONE_BAR} a[href='#{chats_path}'][aria-current='page']"
    assert_no_selector "#{PHONE_BAR} a[href='#{root_path}'][aria-current]"

    page.go_back
    assert_current_path root_path
    assert_selector "[data-testid='home-cards']"
    assert_selector "#{PHONE_BAR} a[href='#{root_path}'][aria-current='page']"
    assert_no_selector "#{PHONE_BAR} a[href='#{chats_path}'][aria-current]"
  end

  # acceptance-chat-back-swipe, acceptance-chat-back-second
  test "phone reload of an open chat does not duplicate threads list in browser history" do
    page.driver.browser.manage.window.resize_to(390, 844)
    chat = chats(:one)

    visit root_path
    within(PHONE_BAR) { click_link "Assistant" }
    assert_current_path chats_path
    assert_selector "[data-testid='chat-threads-list']"

    find("[data-testid='chat-thread-link'][href='#{chat_path(chat)}']").click
    assert_current_path chat_path(chat)
    assert_selector "[data-testid='chat-conversation']"

    page.refresh
    assert_current_path chat_path(chat)
    assert_selector "[data-testid='chat-conversation']"

    page.go_back
    assert_current_path chats_path
    assert_selector "[data-testid='chat-threads-list']"
    assert_selector "#{PHONE_BAR} a[href='#{chats_path}'][aria-current='page']"

    page.go_back
    assert_current_path root_path
    assert_selector "[data-testid='home-cards']"
    assert_selector "#{PHONE_BAR} a[href='#{root_path}'][aria-current='page']"
  end

  # acceptance-chat-back-control, acceptance-chat-back-control-home
  test "phone header back control pops history cleanly so a later swipe back returns to Home" do
    page.driver.browser.manage.window.resize_to(390, 844)
    chat = chats(:one)

    visit root_path
    within(PHONE_BAR) { click_link "Assistant" }
    assert_current_path chats_path

    find("[data-testid='chat-thread-link'][href='#{chat_path(chat)}']").click
    assert_current_path chat_path(chat)

    find("#chat-nav-back").click
    assert_current_path chats_path
    assert_selector "[data-testid='chat-threads-list']"
    assert_selector "#{PHONE_BAR} a[href='#{chats_path}'][aria-current='page']"

    page.go_back
    assert_current_path root_path
    assert_selector "[data-testid='home-cards']"
    assert_selector "#{PHONE_BAR} a[href='#{root_path}'][aria-current='page']"
  end

  # acceptance-chat-back-new
  test "phone new chat flows return to threads list before sending, after sending, and from menu Start new chat" do
    with_env_overrides OPENAI_ACCESS_TOKEN: "test-token" do
      page.driver.browser.manage.window.resize_to(390, 844)
      Chat.any_instance.stubs(:ask_assistant_later)

      visit chats_path
      assert_selector "[data-testid='chat-threads-list']"

      # Back before sending returns to threads list.
      find("#new-chat").click
      assert_current_path new_chat_path
      assert_selector "#chat-nav-back svg path[d='m15 18-6-6 6-6']"
      page.go_back
      assert_current_path chats_path
      assert_selector "[data-testid='chat-threads-list']"

      # Sending from /chats/new replaces /chats/new so Back lands on /chats showing the new chat.
      find("#new-chat").click
      assert_current_path new_chat_path

      find("[data-testid='chat-composer-input']").set("How much did I spend on groceries?")
      find("[data-testid='chat-composer-submit']").click

      assert_selector "[data-testid='chat-messages']", text: "How much did I spend on groceries?"
      new_chat = @user.chats.order(created_at: :desc).first
      assert_current_path chat_path(new_chat), ignore_query: true

      page.go_back
      assert_current_path chats_path
      assert_selector "[data-testid='chat-threads-list']"
      assert_text "How much did I spend on groceries?"

      # "Start new chat" from inside an open chat replaces the open chat so Back lands on /chats.
      find("[data-testid='chat-thread-link'][href='#{chat_path(new_chat)}']").click
      assert_current_path chat_path(new_chat)

      find("[data-testid='chat-conversation'] nav [data-DS--menu-target='button']").click
      click_link I18n.t("chats.chat_nav.start_new_chat")
      assert_current_path new_chat_path

      page.go_back
      assert_current_path chats_path
      assert_selector "[data-testid='chat-threads-list']"
    end
  end

  test "phone first message from empty /chats advances so Back lands on /chats listing the new chat" do
    with_env_overrides OPENAI_ACCESS_TOKEN: "test-token" do
      page.driver.browser.manage.window.resize_to(390, 844)
      @user.chats.destroy_all
      Chat.any_instance.stubs(:ask_assistant_later)

      visit chats_path
      find("[data-testid='chat-composer-input']").set("First phone question")
      find("[data-testid='chat-composer-submit']").click

      assert_selector "[data-testid='chat-messages']", text: "First phone question"
      created_chat = @user.chats.order(created_at: :desc).first
      assert_current_path chat_path(created_chat), ignore_query: true

      page.go_back
      assert_current_path chats_path
      assert_selector "[data-testid='chat-threads-list']"
      assert_text "First phone question"
    end
  end

  # acceptance-chat-back-direct
  test "phone direct entry from Home To review card seeds threads list beneath chat, then returns to Home" do
    with_env_overrides OPENAI_ACCESS_TOKEN: "test-token" do
      page.driver.browser.manage.window.resize_to(390, 844)
      Chat.any_instance.stubs(:ask_assistant_later)

      visit root_path
      assert_selector "[data-testid='home-review']"

      find("[data-testid='home-review'] button").click
      assert_selector "[data-testid='chat-conversation']"
      created_chat = @user.chats.order(created_at: :desc).first
      assert_current_path chat_path(created_chat), ignore_query: true

      page.go_back
      assert_current_path chats_path
      assert_selector "[data-testid='chat-threads-list']"
      assert_selector "#{PHONE_BAR} a[href='#{chats_path}'][aria-current='page']"

      page.go_back
      assert_current_path root_path
      assert_selector "[data-testid='home-cards']"
      assert_selector "#{PHONE_BAR} a[href='#{root_path}'][aria-current='page']"
    end
  end

  # acceptance-chat-back-after-link + direct URL entry + restoration without re-seeding
  test "phone Back after an in-app link restores the open chat, then a second Back lands on threads list" do
    with_env_overrides OPENAI_ACCESS_TOKEN: "test-token" do
      page.driver.browser.manage.window.resize_to(390, 844)
      chat = chats(:one)
      url = Assistant::PageLink.page("transactions")
      messages(:chat1_assistant_response).update!(content: "Review [your transactions](#{url}).")

      # Direct URL entry (e.g. notification or bookmark) seeds /chats once and never re-seeds on restoration.
      visit chat_path(chat)
      assert_selector "[data-testid='chat-conversation']"

      click_link "your transactions"
      assert_current_path transactions_path, ignore_query: true

      # First Back restores the open chat without re-seeding a duplicate /chats.
      page.go_back
      assert_current_path chat_path(chat)
      assert_link "your transactions"

      # Second Back lands on threads list with Assistant marked in the bar.
      page.go_back
      assert_current_path chats_path
      assert_selector "[data-testid='chat-threads-list']"
      assert_selector "#{PHONE_BAR} a[href='#{chats_path}'][aria-current='page']"
    end
  end

  # acceptance-chat-back-desktop-sidebar
  test "desktop sidebar thread switching and back to threads keeps Home open and browser history unchanged" do
    with_env_overrides OPENAI_ACCESS_TOKEN: "test-token" do
      page.driver.browser.manage.window.resize_to(1440, 900)
      chat = chats(:one)
      @user.update!(show_ai_sidebar: true, last_viewed_chat: nil)

      visit root_path
      assert_selector "[data-testid='home-cards']"
      assert_selector "#chat-container turbo-frame#sidebar_chat"

      initial_history_length = page.evaluate_script("window.history.length")

      within "#chat-container" do
        assert_selector "[data-testid='chat-threads-list']"
        find("[data-testid='chat-thread-link'][href='#{chat_path(chat)}']").click

        assert_selector "[data-testid='chat-conversation']"
        assert_selector "#chat-nav-back svg path[d='M4 5h16']"
        assert_no_selector "#chat-nav-back svg path[d='m15 18-6-6 6-6']"

        find("#chat-nav-back").click
        assert_selector "[data-testid='chat-threads-list']"
        assert_selector "h1", text: I18n.t("chats.index.chats")
      end

      assert_current_path root_path
      assert_selector "[data-testid='home-cards']"
      assert_equal initial_history_length, page.evaluate_script("window.history.length")
    end
  end

  # acceptance-chat-back-desktop-sidebar
  test "desktop sidebar rename keeps Home open when clicking the renamed thread" do
    with_env_overrides OPENAI_ACCESS_TOKEN: "test-token" do
      page.driver.browser.manage.window.resize_to(1440, 900)
      chat = chats(:one)
      @user.update!(show_ai_sidebar: true, last_viewed_chat: nil)

      visit root_path
      assert_selector "[data-testid='home-cards']"
      assert_selector "#chat-container turbo-frame#sidebar_chat"

      initial_history_length = page.evaluate_script("window.history.length")

      within "#chat-container" do
        assert_selector "[data-testid='chat-threads-list']"
        title_frame = find("turbo-frame#title_chat_#{chat.id}")
        row = title_frame.ancestor("div.flex.items-center.justify-between")

        within(row) do
          find("[data-DS--menu-target='button']").click
          click_link I18n.t("chats.chat.edit_chat_title")
        end

        input = find("turbo-frame#title_chat_#{chat.id} input[name='chat[title]']")
        input.set("Renamed sidebar thread")
        input.send_keys(:enter)

        renamed_link = find("turbo-frame#title_chat_#{chat.id} [data-testid='chat-thread-link'][data-turbo-frame='sidebar_chat']", text: "Renamed sidebar thread")
        renamed_link.click

        assert_selector "[data-testid='chat-conversation']"
        assert_selector "turbo-frame#title_chat_#{chat.id} h3", text: "Renamed sidebar thread"
      end

      assert_current_path root_path
      assert_selector "[data-testid='home-cards']"
      assert_equal initial_history_length, page.evaluate_script("window.history.length")
    end
  end
end

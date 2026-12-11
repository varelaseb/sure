require "test_helper"

module Prototype
  class ChatBackControllerTest < ActionDispatch::IntegrationTest
    test "GET /prototype/chat-back renders threads list with full-page Turbo Drive links and no sidebar duplication" do
      get prototype_chat_back_path

      assert_response :success
      assert_select "[data-testid='chat-threads-list']", count: 1
      assert_select "[data-testid='chat-thread-link']", count: 3
      assert_select "#desktop-chrome-right", count: 0
      assert_select "turbo-frame#sidebar_chat", count: 0
      assert_select "#chat-container", count: 0

      links = css_select("[data-testid='chat-thread-link']")
      assert_equal "December budget check", links.first.text.strip
      assert_equal "_top", links.first["data-turbo-frame"]
      assert_match %r{\A/prototype/chat-back/chats/[^?]+\z}, links.first["href"]

      main_ids = css_select("#main [id]").map { |el| el["id"] }
      assert_equal main_ids.uniq, main_ids, "expected no duplicate DOM IDs inside #main"
    end

    test "GET /prototype/chat-back?direction=labeled-back preserves direction on thread links" do
      get prototype_chat_back_path(direction: "labeled-back")

      assert_response :success
      links = css_select("[data-testid='chat-thread-link']")
      assert_equal 3, links.size
      links.each do |link|
        assert_match %r{\A/prototype/chat-back/chats/[^?]+\?direction=labeled-back\z}, link["href"]
        assert_equal "_top", link["data-turbo-frame"]
      end
    end

    test "GET /prototype/chat-back/chats/:id renders chevron back button with All chats label and no menu icon" do
      get prototype_chat_back_path
      chat_href = css_select("[data-testid='chat-thread-link']").first["href"]

      get chat_href

      assert_response :success
      assert_select "[data-testid='chat-conversation']", count: 1
      assert_select "#desktop-chrome-right", count: 0
      assert_select "turbo-frame#sidebar_chat", count: 0
      assert_select "#chat-container", count: 0

      assert_select "#chat-nav-back", count: 1
      back_link = css_select("#chat-nav-back").first
      assert_equal prototype_chat_back_path, back_link["href"]
      assert_equal "All chats", back_link["aria-label"]
      assert_equal "_top", back_link["data-turbo-frame"]
      assert_equal "history-back", back_link["data-controller"]
      assert_equal "click->history-back#back", back_link["data-action"]
      assert_select "#chat-nav-back svg path[d='m15 18-6-6 6-6']", count: 1
      assert_select "#chat-nav-back svg path[d='M4 5h16']", count: 0
      assert_equal "", back_link.text.strip

      assert_includes response.body, "How is my December budget looking so far?"
      assert_includes response.body, "Three Rappi orders"
    end

    test "GET /prototype/chat-back/chats/:id?direction=labeled-back renders chevron icon and visible Chats label" do
      get prototype_chat_back_path(direction: "labeled-back")
      chat_href = css_select("[data-testid='chat-thread-link']").first["href"]

      get chat_href

      assert_response :success
      assert_select "[data-testid='chat-conversation']", count: 1
      assert_select "#chat-nav-back", count: 1
      back_link = css_select("#chat-nav-back").first
      assert_equal prototype_chat_back_path(direction: "labeled-back"), back_link["href"]
      assert_equal "_top", back_link["data-turbo-frame"]
      assert_select "#chat-nav-back svg path[d='m15 18-6-6 6-6']", count: 1
      assert_select "#chat-nav-back svg path[d='M4 5h16']", count: 0
      assert_equal "Chats", back_link.text.strip
    end

    test "prototype routes reject non-dev/non-test environments" do
      Rails.stubs(:env).returns(ActiveSupport::StringInquirer.new("production"))

      get prototype_chat_back_path
      assert_response :not_found
    end

    test "non-chat pages keep the desktop right sidebar untouched" do
      sign_in users(:family_admin)
      get root_path

      assert_response :success
      assert_select "#desktop-chrome-right", count: 1

      get desktop_chrome_path

      assert_response :success
      assert_select "#chat-container", count: 1
      assert_select "turbo-frame#sidebar_chat", count: 1
    end
  end
end

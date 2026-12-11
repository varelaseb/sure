require "test_helper"

class DesktopChromesControllerTest < ActionDispatch::IntegrationTest
  include SqlQueryCapture

  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    @family = @user.family
  end

  test "requires authentication" do
    get desktop_chrome_path
    assert_redirected_to new_session_path
  end

  test "default page HTML omits desktop sidebars and stays under 100 KB on Home" do
    sign_in @user

    get root_path
    assert_response :ok

    assert_select "#desktop-chrome-left[data-turbo-permanent]", count: 1
    assert_select "#desktop-chrome-left *", count: 0
    assert_select "#desktop-chrome-right[data-turbo-permanent]", count: 1
    assert_select "#desktop-chrome-right *", count: 0
    assert_select "[data-app-layout-target='leftSidebar']", count: 0
    assert_select "[data-app-layout-target='rightSidebar']", count: 0
    assert_select "#sidebar-scroll", count: 0
    assert_select "#account-sidebar-tabs", count: 0
    assert_select "#chat-container", count: 0
    assert_select "#sidebar_chat", count: 0
    assert_operator response.body.bytesize, :<, 100_000, "Home HTML was #{response.body.bytesize} bytes"
  end

  test "chats page renders a single #sidebar_chat frame in the default layout" do
    sign_in @user

    get chats_path
    assert_response :ok

    assert_select "#sidebar_chat", count: 1
    assert_select "#main #sidebar_chat", count: 1
  end

  test "Home counts unread insights with a single SQL query across mobile and desktop top bars" do
    sign_in @user
    unread = @family.insights.visible.active.count
    assert_operator unread, :>, 0, "fixtures need an unread insight"

    ActiveRecord::Base.connection.clear_query_cache
    queries = capture_sql_queries { get root_path }

    assert_response :ok
    insight_count_queries = queries.select { |sql| sql.match?(/SELECT COUNT\(\*\) FROM "insights"/i) }
    assert_equal 1, insight_count_queries.size, "expected 1 unread insight count query, got #{insight_count_queries.size}"
    assert_select "[data-insights-badge] [data-insights-count]", text: unread.to_s, count: 2
  end

  test "GET /desktop_chrome renders desktop left rail, account sidebar, and right AI sidebar" do
    sign_in @user

    get desktop_chrome_path
    assert_response :ok

    assert_select "[data-desktop-chrome-slot='left']" do
      assert_select "nav ul li a[href=?][aria-current='page']", root_path
      assert_select "nav ul li a[href=?]", transactions_path
      assert_select "nav ul li a[href=?]", bills_path
      assert_select "nav ul li a[href=?]", plan_path
      assert_select "[data-app-layout-target='leftSidebar'] #sidebar-scroll #account-sidebar-tabs"
    end

    assert_select "[data-desktop-chrome-slot='right']" do
      assert_select "[data-app-layout-target='rightSidebar'] #chat-container turbo-frame#sidebar_chat", count: 1
    end
  end

  test "GET /desktop_chrome omits the right AI sidebar when assistant type is mcp_only" do
    sign_in @user
    @family.update!(assistant_type: "mcp_only")

    get desktop_chrome_path
    assert_response :ok

    assert_select "[data-desktop-chrome-slot='left']", count: 1
    assert_select "[data-desktop-chrome-slot='right']", count: 0
    assert_select "#chat-container", count: 0
  end

  test "GET /desktop_chrome omits #sidebar_chat when requested for a /chats path" do
    sign_in @user

    get desktop_chrome_path(path: chats_path)
    assert_response :ok
    assert_select "#chat-container", count: 1
    assert_select "#sidebar_chat", count: 0
    assert_select "[data-desktop-chrome-chat-slot][data-chat-src]", count: 1

    if (chat = @user.chats.first)
      get desktop_chrome_path(path: chat_path(chat))
      assert_response :ok
      assert_select "#sidebar_chat", count: 0
    end
  end

  test "GET /desktop_chrome marks active nav item and active account from path" do
    sign_in @user
    account = accounts(:depository)

    get desktop_chrome_path(path: transactions_path)
    assert_response :ok
    assert_select "nav ul li a[href=?][aria-current='page']", transactions_path
    assert_select "nav ul li a[href=?][aria-current]", root_path, count: 0

    get desktop_chrome_path(path: budgets_path)
    assert_response :ok
    assert_select "nav ul li a[href=?][aria-current='page']", plan_path

    get desktop_chrome_path(path: account_path(account))
    assert_response :ok
    assert_select "#sidebar-scroll a[href=?][data-active-account]", account_path(account)
  end

  test "GET /desktop_chrome falls back to root when path is unsafe" do
    sign_in @user

    get desktop_chrome_path(path: "//evil.example/phish")
    assert_response :ok
    assert_select "nav ul li a[href=?][aria-current='page']", root_path
  end
end

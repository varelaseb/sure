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

  test "full-page chats omits #sidebar_chat and hides the duplicate desktop chat sidebar" do
    sign_in @user

    get chats_path
    assert_response :ok

    assert_select "#sidebar_chat", count: 0
    assert_select "#desktop-chrome-right", count: 0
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

  test "desktop_chrome_key changes when accounts are created, updated, or destroyed" do
    sign_in @user

    chrome_key = -> {
      get root_path
      assert_response :ok
      css_select("[data-desktop-chrome-key-value]").first["data-desktop-chrome-key-value"]
    }

    initial_key = chrome_key.call

    account = @family.accounts.create!(
      name: "Chrome Key Checking",
      balance: 250,
      currency: @family.currency,
      accountable: Depository.new
    )
    created_key = chrome_key.call
    refute_equal initial_key, created_key, "creating an account should bust desktop_chrome_key"

    travel 2.seconds do
      account.update!(name: "Chrome Key Checking Renamed")
      updated_key = chrome_key.call
      refute_equal created_key, updated_key, "updating an account should bust desktop_chrome_key"

      account.destroy!
      destroyed_key = chrome_key.call
      refute_equal updated_key, destroyed_key, "destroying an account should bust desktop_chrome_key"
    end
  end

  test "desktop_chrome_key reflects shares, conversion mode, Brandfetch settings, and is deterministic across Ruby processes" do
    sign_in @user
    manual_order = { "depository" => [ accounts(:depository).id ] }
    expanded_groups = %w[depository credit_card]
    @user.update!(
      preferences: (@user.preferences || {}).merge(
        "manual_account_order" => manual_order,
        "always_expanded_account_groups" => expanded_groups
      )
    )

    chrome_key = -> {
      get root_path
      assert_response :ok
      css_select("[data-desktop-chrome-key-value]").first["data-desktop-chrome-key-value"]
    }

    key_before = chrome_key.call

    # Independent Ruby process with its own hash seed produces identical digests
    require "open3"
    expected_digests, status = Open3.capture2(
      RbConfig.ruby, "-rdigest", "-rjson", "-e",
      "puts Digest::SHA256.hexdigest(ARGV[0]); puts Digest::SHA256.hexdigest(ARGV[1])",
      manual_order.to_json,
      expanded_groups.sort.to_json
    )
    assert status.success?
    manual_digest, expanded_digest = expected_digests.lines.map(&:strip)
    assert_includes key_before, manual_digest
    assert_includes key_before, expanded_digest

    # Changing converted_amounts busts the key via ExchangeRate.conversion_cache_key
    @user.update!(converted_amounts: @user.converted_amounts == "market" ? "conservative" : "market")
    key_after_conversion = chrome_key.call
    refute_equal key_before, key_after_conversion

    # Changing Brandfetch settings busts the key
    original_logo_size = Setting.brand_fetch_logo_size
    Setting.stubs(:brand_fetch_logo_size).returns("#{original_logo_size}-alt")
    key_after_brandfetch = chrome_key.call
    refute_equal key_after_conversion, key_after_brandfetch

    # AccountShare changes bust the key
    member_account = @family.accounts.create!(
      name: "Member Shared Checking",
      balance: 100,
      currency: @family.currency,
      owner: users(:family_member),
      accountable: Depository.new
    )
    key_before_share = chrome_key.call
    share = AccountShare.create!(account: member_account, user: @user, permission: "read_only")
    key_after_share = chrome_key.call
    refute_equal key_before_share, key_after_share
    share.destroy!
  end
end

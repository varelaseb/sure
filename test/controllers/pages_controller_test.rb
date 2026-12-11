require "test_helper"

class PagesControllerTest < ActionDispatch::IntegrationTest
  include EntriesTestHelper
  include SqlQueryCapture

  setup do
    sign_in @user = users(:family_admin)
    @intro_user = users(:intro_user)
    @family = @user.family
  end

  test "dashboard" do
    get root_path
    assert_response :ok
  end

  test "dashboard has no chat sidebar or toggle when the assistant type is mcp_only" do
    get root_path
    assert_select "#desktop-chrome-right", count: 1
    assert_select "[data-action='app-layout#toggleRightSidebar']", count: 1
    get desktop_chrome_path
    assert_select "#chat-container", count: 1

    @family.update!(assistant_type: "mcp_only")
    get root_path

    assert_response :ok
    assert_select "#desktop-chrome-right", count: 0
    assert_select "[data-action='app-layout#toggleRightSidebar']", count: 0
    assert_select "a[href='#{chats_path}']", count: 0

    get desktop_chrome_path
    assert_select "#chat-container", count: 0
  end

  test "inactive user's existing session is revoked" do
    session_record = @user.sessions.order(:created_at).last
    @user.update_column(:active, false)

    get root_path

    assert_redirected_to new_session_path
    assert_not Session.exists?(session_record.id)
  end

  test "intro page requires guest role" do
    get intro_path

    assert_redirected_to root_path
    assert_equal "Intro is only available to guest users.", flash[:alert]
  end

  test "intro page is accessible for guest users" do
    sign_in @intro_user

    get intro_path

    assert_response :ok
  end

  test "dashboard mounts no release highlight while the popup is off" do
    @user.update!(preferences: {})

    get root_path

    assert_response :ok
    assert_select "[data-controller='release-highlight']", count: 0
  end

  test "dashboard mounts the release highlight when the deployed release is unseen" do
    @user.update!(preferences: {})
    ReleaseHighlights.stubs(:eligible?).returns(true)

    get root_path

    assert_response :ok
    assert_select "[data-controller='release-highlight'][data-release-highlight-tag-value=?]", Sure.version.to_release_tag
  end

  test "dashboard omits the release highlight once the deployed release was seen" do
    @user.mark_release_seen!(Sure.version.to_release_tag)

    get root_path

    assert_response :ok
    assert_select "[data-controller='release-highlight']", count: 0
  end

  test "changelog" do
    VCR.use_cassette("git_repository_provider/fetch_latest_release_notes") do
      get changelog_path
      assert_response :ok
      assert_select "[data-breadcrumbs]", text: /What's new/
    end
  end

  test "changelog with nil release notes" do
    # Mock the GitHub provider to return nil (simulating API failure or no releases)
    github_provider = mock
    github_provider.expects(:fetch_latest_release_notes).returns(nil)
    Provider::Registry.stubs(:get_provider).with(:github).returns(github_provider)

    get changelog_path
    assert_response :ok
    assert_select "h2", text: "Release notes unavailable"
    assert_select "a[href='https://github.com/we-promise/sure/releases']"
  end

  test "changelog with incomplete release notes" do
    # Mock the GitHub provider to return incomplete data (missing some fields)
    github_provider = mock
    incomplete_data = {
      avatar: nil,
      username: "maybe-finance",
      name: "Test Release",
      published_at: nil,
      body: nil
    }
    github_provider.expects(:fetch_latest_release_notes).returns(incomplete_data)
    Provider::Registry.stubs(:get_provider).with(:github).returns(github_provider)

    get changelog_path
    assert_response :ok
    assert_select "h2", text: "Test Release"
    # Should not crash even with nil values
  end

  test "feedback" do
    get feedback_path
    assert_response :ok
    assert_select "[data-breadcrumbs]", text: /Feedback/
  end

  test "dashboard says which currencies are left out of its totals" do
    @family.accounts.create!(name: "KRW Savings", balance: 1_000_000, currency: "KRW", accountable: Depository.new)

    get root_path
    assert_response :ok

    assert_select "[data-testid='missing-exchange-rates']", text: /No exchange rate from KRW to USD is stored yet, so some totals may leave out amounts in KRW/
  end

  test "dashboard does not name the currency of an account the member cannot see" do
    @family.accounts.create!(name: "Admin KRW", owner: users(:family_admin), balance: 1_000_000, currency: "KRW", accountable: Depository.new)
    sign_in users(:family_member)

    get root_path
    assert_response :ok

    assert_select "[data-testid='missing-exchange-rates']", count: 0
  end

  test "dashboard shows no exchange rate notes when every rate is current" do
    @family.accounts.create!(name: "EUR Savings", balance: 100, currency: "EUR", accountable: Depository.new)
    ExchangeRate.create!(from_currency: "EUR", to_currency: @family.currency, date: Date.current, rate: 1.1)

    get root_path
    assert_response :ok

    assert_select "[data-testid='missing-exchange-rates']", count: 0
    assert_select "[data-testid='stale-exchange-rates']", count: 0
  end

  test "dashboard says when today's totals use an out-of-date rate" do
    rate_date = 30.days.ago.to_date
    @family.accounts.create!(name: "JPY Savings", balance: 1_000_000, currency: "JPY", accountable: Depository.new)
    ExchangeRate.create!(from_currency: "JPY", to_currency: "USD", date: rate_date, rate: 0.0067)

    get root_path
    assert_response :ok

    assert_select "[data-testid='stale-exchange-rates']", text: /JPY from #{Regexp.escape(I18n.l(rate_date, format: :long))}/
    assert_select "[data-testid='missing-exchange-rates']", count: 0
  end

  test "a repeat dashboard load reads the exchange rate note currencies from the cache" do
    Rails.stubs(:cache).returns(ActiveSupport::Cache::MemoryStore.new)
    @family.accounts.create!(name: "KRW Savings", balance: 1_000_000, currency: "KRW", accountable: Depository.new)
    currency_lists = /SELECT DISTINCT "(accounts|entries|trades|holdings)"."currency"/

    first, second = 2.times.map do
      ActiveRecord::Base.connection.clear_query_cache
      queries = capture_sql_queries { get root_path }
      assert_select "[data-testid='missing-exchange-rates']", text: /KRW/
      queries
    end

    assert_operator first.grep(currency_lists).size, :>, 0
    assert_empty second.grep(currency_lists)
    assert_operator second.size, :<, first.size
  end
end

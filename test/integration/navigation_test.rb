require "test_helper"

# The phone bar holds Home, Goals and Assistant; the desktop sidebar keeps
# every page (docs/specs/navigation.spec.html).
class NavigationTest < ActionDispatch::IntegrationTest
  PHONE_BAR = "nav[data-viewport-target=bottomNav]".freeze
  PHONE_TOP = "nav[data-mobile-top-nav]".freeze

  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    sign_in @user
  end

  test "the phone bar holds Home, Goals and Assistant, in that order" do
    get root_path

    assert_response :success
    assert_equal [ root_path, goals_path, chats_path ], phone_bar_links
    assert_select "#{PHONE_BAR} a[href=?][aria-current=page]", root_path
  end

  test "the phone top bar has no menu button, and the profile menu keeps Settings and Log out" do
    get root_path

    assert_select "#{PHONE_TOP} button[data-action*='openMobileSidebar']", count: 0
    assert_select "#{PHONE_TOP} [data-action*='toggleLeftSidebar']", count: 0
    assert_select PHONE_TOP do
      assert_select "a, button", text: I18n.t("users.user_menu.settings")
      assert_select "a, button", text: I18n.t("users.user_menu.log_out")
    end
  end

  test "the phone top bar offers Insights, then the privacy toggle, then the profile menu" do
    get root_path

    assert_select PHONE_TOP do |nav|
      html = nav.first.to_html
      insights = html.index(%(href="#{insights_path}"))
      privacy = html.index(%(data-privacy-mode-target="toggle"))
      profile = html.index(I18n.t("users.user_menu.aria_label", default: "Open account menu"))
      assert [ insights, privacy, profile ].all?, "missing from the top bar: #{[ insights, privacy, profile ].inspect}"
      assert_equal [ insights, privacy, profile ].sort, [ insights, privacy, profile ]
      assert_select "button[data-privacy-mode-target=toggle][aria-label=?]", I18n.t("layouts.application.privacy_mode"), count: 1
    end
  end

  test "Goals opens the goals page, marked in the phone bar" do
    get goals_path

    assert_response :success
    assert_select "#{PHONE_BAR} a[href=?][aria-current=page]", goals_path
    assert_select "#{PHONE_BAR} a[aria-current=page]", count: 1
  end

  test "the Assistant tab shows only while the family's assistant is on" do
    @user.family.update!(assistant_type: "mcp_only")

    get root_path

    assert_equal [ root_path, goals_path ], phone_bar_links
  end

  test "without the preview flag the Goals tab drops out rather than lead to a redirect" do
    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => false))

    get root_path

    assert_equal [ root_path, chats_path ], phone_bar_links
  end

  test "the desktop sidebar keeps every page" do
    get root_path

    desktop = css_select("ul li a").map { |link| link["href"] }
    assert_equal [ root_path, transactions_path, bills_path, financial_tasks_path, cash_forecast_path, reports_path, plan_path, portfolio_path ], desktop

    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => false))
    get root_path

    desktop = css_select("ul li a").map { |link| link["href"] }
    assert_equal [ root_path, transactions_path, financial_tasks_path, cash_forecast_path, reports_path, budgets_path ], desktop
  end

  test "Financial tasks is a desktop sidebar item, never a phone bar tab" do
    get root_path

    assert_select "ul li a[href=?]", financial_tasks_path, count: 1
    assert_select "#{PHONE_BAR} a[href=?]", financial_tasks_path, count: 0
  end

  private
    def phone_bar_links
      css_select("#{PHONE_BAR} a").map { |link| link["href"] }
    end
end

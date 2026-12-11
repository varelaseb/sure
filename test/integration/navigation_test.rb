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
    get desktop_chrome_path

    desktop = css_select("ul li a").map { |link| link["href"] }
    assert_equal [ root_path, transactions_path, bills_path, financial_tasks_path, cash_forecast_path, reports_path, plan_path, portfolio_path ], desktop

    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => false))
    get desktop_chrome_path

    desktop = css_select("ul li a").map { |link| link["href"] }
    assert_equal [ root_path, transactions_path, financial_tasks_path, cash_forecast_path, reports_path, budgets_path ], desktop
  end

  test "the desktop rail holds no community chat link, and the profile menu keeps Contact and What's new" do
    get root_path

    chat_links = css_select("a[href*='discord.gg']")
    assert chat_links.any?
    assert chat_links.all? { |link| link.text.strip == I18n.t("users.user_menu.contact") },
      "community chat linked outside the profile menu's Contact"
    assert_select PHONE_TOP do
      assert_select "a", text: I18n.t("users.user_menu.contact")
      assert_select "a[href=?]", changelog_path, text: I18n.t("users.user_menu.changelog")
    end
  end

  test "the profile menu keeps Feedback when not self-hosted" do
    Rails.configuration.stubs(:app_mode).returns("managed".inquiry)

    get root_path

    assert_select "#{PHONE_TOP} a[href=?]", feedback_path, text: I18n.t("users.user_menu.feedback")
  end

  test "the insights bulb shows with its unread count in both top bars only while an insight is unread" do
    unread = @user.family.insights.visible.active.count
    assert_operator unread, :>, 0, "fixtures need an unread insight"

    get root_path

    assert_select "[data-insights-badge] a[href=?]", insights_path, count: 2
    assert_select "[data-insights-badge] [data-insights-count]", text: unread.to_s, count: 2

    @user.family.insights.active.update_all(status: "read")
    get root_path

    assert_select "a[href=?]", insights_path, count: 0
    assert_select "[data-insights-badge]", count: 2
  end

  private
    def phone_bar_links
      css_select("#{PHONE_BAR} a").map { |link| link["href"] }
    end
end

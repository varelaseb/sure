require "application_system_test_case"

class DesktopChromeTest < ApplicationSystemTestCase
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    sign_in @user
  end

  teardown do
    page.driver.browser.manage.window.resize_to(1400, 1400)
  end

  test "phone viewport omits desktop sidebars and renders a single #sidebar_chat on /chats" do
    page.driver.browser.manage.window.resize_to(390, 844)
    visit root_path

    assert_selector "nav[data-viewport-target=bottomNav]"
    assert_no_selector "[data-app-layout-target='leftSidebar']", visible: :all
    assert_no_selector "[data-app-layout-target='rightSidebar']", visible: :all
    assert_no_selector "#sidebar-scroll", visible: :all
    assert_no_selector "#chat-container", visible: :all
    assert_no_selector "#sidebar_chat", visible: :all
    assert_nil page.evaluate_script("window.__sidebarScrollPreserve?.groupStates")

    visit chats_path
    assert_selector "#main turbo-frame#sidebar_chat", count: 1
    assert_equal 1, page.evaluate_script("document.querySelectorAll('#sidebar_chat').length")
  end

  test "resizing from phone to desktop loads desktop chrome dynamically" do
    page.driver.browser.manage.window.resize_to(390, 844)
    visit root_path
    assert_no_selector "[data-app-layout-target='leftSidebar']", visible: :all

    page.driver.browser.manage.window.resize_to(1440, 900)

    assert_selector "#desktop-chrome-left nav ul li a[href='#{transactions_path}']"
    assert_selector "[data-app-layout-target='leftSidebar'] #sidebar-scroll"
    assert_selector "[data-app-layout-target='rightSidebar'] #chat-container"
  end

  test "desktop viewport persists sidebars across navigation, updates active links, and keeps one #sidebar_chat on /chats" do
    page.driver.browser.manage.window.resize_to(1440, 900)
    visit root_path

    rail = "#desktop-chrome-left nav"
    assert_selector "#{rail} a[href='#{root_path}'][aria-current='page']"
    assert_selector "#{rail} a[href='#{transactions_path}']"
    assert_selector "#{rail} a[href='#{bills_path}']"
    assert_selector "#{rail} a[href='#{plan_path}']"
    assert_selector "#sidebar-scroll #account-sidebar-tabs"
    assert_selector "[data-app-layout-target='rightSidebar'] #chat-container turbo-frame#sidebar_chat"

    page.execute_script("document.getElementById('sidebar-scroll').dataset.persisted = 'yes'")
    find("#sidebar-scroll details", match: :first).find("summary").click
    assert_selector "#sidebar-scroll details[open]"

    within(rail) { find("a[href='#{transactions_path}']").click }
    assert_current_path transactions_path
    assert_selector "#{rail} a[href='#{transactions_path}'][aria-current='page']"
    assert_no_selector "#{rail} a[href='#{root_path}'][aria-current]"
    assert_selector "#sidebar-scroll[data-persisted='yes']"
    assert_selector "#sidebar-scroll details[open]"

    within(rail) { find("a[href='#{plan_path}']").click }
    assert_current_path plan_path
    assert_selector "#{rail} a[href='#{plan_path}'][aria-current='page']"
    assert_selector "#sidebar-scroll[data-persisted='yes']"

    find("#sidebar-scroll details[open] a[href^='/accounts/']", match: :first).click
    assert_selector "#sidebar-scroll a[data-active-account]"
    assert_selector "#sidebar-scroll[data-persisted='yes']"

    page.execute_script("Turbo.visit(#{chats_path.to_json})")
    assert_current_path chats_path
    assert_selector "#main turbo-frame#sidebar_chat", count: 1
    assert_equal 1, page.evaluate_script("document.querySelectorAll('#sidebar_chat').length")

    within(rail) { find("ul li a[href='#{root_path}']").click }
    assert_current_path root_path
    assert_selector "#{rail} ul li a[href='#{root_path}'][aria-current='page']"
    assert_selector "[data-app-layout-target='rightSidebar'] turbo-frame#sidebar_chat", count: 1
    assert_equal 1, page.evaluate_script("document.querySelectorAll('#sidebar_chat').length")
  end
end

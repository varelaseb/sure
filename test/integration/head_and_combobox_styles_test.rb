require "test_helper"

class HeadAndComboboxStylesTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    sign_in @user
    ensure_tailwind_build
  end

  test "layout emits a single head tag with lean boot modulepreloads and no global combobox stylesheet" do
    get root_url

    assert_response :success
    assert_equal 1, response.body.scan(/<head\b/i).size, "expected exactly one <head> tag"
    assert_equal 1, response.body.scan(/<\/head>/i).size, "expected exactly one </head> closing tag"
    assert_select "link[rel='stylesheet'][href*='hotwire_combobox']", count: 0

    preloads = css_select("head link[rel='modulepreload']").map { |el| el["href"] }
    assert_operator preloads.size, :<=, 12, "expected <= 12 core boot modulepreloads, got #{preloads.size}: #{preloads.inspect}"
    assert preloads.any? { |href| href.include?("nav_press_controller") }
    assert preloads.any? { |href| href.include?("screen_skeleton_controller") }
    assert preloads.any? { |href| href.include?("viewport_controller") }
    assert preloads.none? { |href| href.include?("d3") || href.include?("pickr") || href.include?("donut_chart_controller") }
  end

  test "budgets page renders inline SSR donut ring without combobox stylesheet or d3 preloads" do
    get budgets_url

    assert_response :success
    assert_equal 1, response.body.scan(/<head\b/i).size
    assert_select "link[rel='stylesheet'][href*='hotwire_combobox']", count: 0
    assert_select "[data-controller='donut-chart'] svg[data-ssr='true'] path.visible-path", minimum: 1
  end

  test "combobox stylesheet loads in head on full-page combobox views" do
    get new_transaction_url(account_id: accounts(:depository).id)

    assert_response :success
    assert_select "head link[rel='stylesheet'][href*='hotwire_combobox']", count: 1
  end

  test "combobox stylesheet loads inside the frame on turbo-frame combobox modal requests" do
    get new_transaction_url(account_id: accounts(:depository).id), headers: { "Turbo-Frame" => "modal" }

    assert_response :success
    assert_select "turbo-frame#modal link[rel='stylesheet'][href*='hotwire_combobox']", count: 1
  end
end

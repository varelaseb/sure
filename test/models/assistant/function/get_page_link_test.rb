require "test_helper"

class Assistant::Function::GetPageLinkTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    @function = Assistant::Function::GetPageLink.new(@user)
  end

  test "names a page the app routes, at an address that opens it" do
    url = @function.call("page" => "transactions")[:url]

    assert_equal "/transactions", URI(url).path
  end

  test "a link opens at the app's public address on the scheme it is served on" do
    mailer = Rails.application.config.action_mailer
    original = mailer.default_url_options
    mailer.default_url_options = { host: "sure.example.test", protocol: "https" }

    url = URI(@function.call("page" => "transactions")[:url])

    assert_equal [ "https", "sure.example.test", "/transactions" ], [ url.scheme, url.host, url.path ]
  ensure
    mailer.default_url_options = original
  end

  test "a month opens Transactions on that month alone" do
    result = @function.call("page" => "transactions", "month" => "2026-02")
    query = Rack::Utils.parse_nested_query(URI(result[:url]).query)

    assert_equal({ "start_date" => "2026-02-01", "end_date" => "2026-02-28" }, query["q"])
  end

  test "a month follows the family's own month start" do
    @user.family.update!(month_start_day: 15)

    query = Rack::Utils.parse_nested_query(URI(@function.call("page" => "transactions", "month" => "2026-02")[:url]).query)

    assert_equal({ "start_date" => "2026-02-15", "end_date" => "2026-03-14" }, query["q"])
  end

  test "dates go only to the page that takes them" do
    assert @function.call("page" => "reports", "month" => "2026-02")[:error]
    assert @function.call("page" => "transactions", "start_date" => "soon")[:error]
  end

  test "every page the desktop sidebar lists is named for a preview user" do
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    @user.family.update!(recurring_transactions_disabled: false)

    assert_equal %w[home transactions bills cash_forecast reports plan budgets goals portfolio].sort,
                 Assistant::PageLink.page_names(@user).sort
    Assistant::PageLink.page_names(@user).each do |page|
      path = URI(@function.call("page" => page)[:url]).path
      assert Rails.application.routes.recognize_path(path), "#{page} routes"
    end
  end

  test "a gated page is never named to a user its guard turns away" do
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => false))

    assert_empty Assistant::PageLink.page_names(@user) & %w[bills plan goals portfolio]
    assert_includes @function.params_schema.dig(:properties, :page, :enum), "budgets"
    assert @function.call("page" => "goals")[:error]
  end
end

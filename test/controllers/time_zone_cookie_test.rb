require "test_helper"

class TimeZoneCookieTest < ActionDispatch::IntegrationTest
  setup do
    ensure_tailwind_build
    sign_in users(:family_admin)
    @session = Current.session
  end

  test "each request keeps the zone the browser reports on its session" do
    cookies[:time_zone] = "Asia/Tokyo"
    get root_path
    assert_equal "Asia/Tokyo", @session.reload.data["time_zone"]

    cookies[:time_zone] = "America/New_York"
    get root_path
    assert_equal "America/New_York", @session.reload.data["time_zone"]
  end

  test "an unknown zone is ignored" do
    cookies[:time_zone] = "Mars/Olympus_Mons"
    get root_path
    assert_nil @session.reload.data["time_zone"]
  end
end

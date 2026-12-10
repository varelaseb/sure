require "application_system_test_case"

# On a phone the pace card's verdict and what this week leaves show without
# scrolling (docs/specs/spending-pace.spec.html#acceptance-phone).
class PaceCardPhoneTest < ApplicationSystemTestCase
  PHONE = [ 390, 844 ].freeze

  setup do
    sign_in users(:family_admin)
    page.driver.browser.manage.window.resize_to(*PHONE)
  end

  teardown do
    page.driver.browser.manage.window.resize_to(1400, 1400)
  end

  test "the verdict and what is left this week show without scrolling" do
    visit root_path

    assert_selector "[data-testid=pace-verdict]"
    %w[pace-verdict pace-line].each do |testid|
      bottom = page.evaluate_script("document.querySelector('[data-testid=#{testid}]').getBoundingClientRect().bottom")
      assert_operator bottom, :<=, page.evaluate_script("window.innerHeight"), "#{testid} is below the fold"
    end
  end
end

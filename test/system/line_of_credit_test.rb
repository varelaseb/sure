require "application_system_test_case"

class LineOfCreditTest < ApplicationSystemTestCase
  setup do
    sign_in users(:family_admin)
    @line = families(:dylan_family).accounts.create!(
      name: "Home Equity Line", balance: 20000, currency: "USD", owner: users(:family_admin),
      accountable: Loan.new(subtype: "line_of_credit", initial_balance: 25000)
    )
  end

  test "an owner enters a line of credit's available credit and its page shows it" do
    visit account_path(@line)
    click_on "Overview"
    within("#loan-available-credit") { assert_text "Unknown" }

    find("a[href='#{edit_loan_path(@line)}']", match: :first).click
    within("dialog[open]") do
      find("#loan-available-credit-field input[name='account[accountable_attributes][available_credit]']").set("6000")
      click_on I18n.t("helpers.submit.update", model: "Account")
    end

    assert_no_selector "dialog[open]"
    within("#loan-available-credit") { assert_text "$6,000.00" }
    assert_equal 6000, @line.loan.reload.available_credit
  end
end

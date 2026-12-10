require "test_helper"

class Assistant::Function::UpdateAccountTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    @loan = families(:dylan_family).accounts.create!(
      name: "Loan from Ana", balance: 1000, currency: "USD", accountable: Loan.new, owner: @user
    )
  end

  test "sets the current balance the way the edit form does" do
    result = call_tool(@loan, "balance" => 750)

    assert result[:success], result[:message]
    assert_equal "1000.0", result[:before][:balance]
    assert_equal 750, @loan.reload.balance
  end

  test "renames and locks the name against sync" do
    result = call_tool(@loan, "name" => "Ana, car loan")

    assert result[:success], result[:message]
    assert_equal "Ana, car loan", @loan.reload.name
    assert @loan.locked?(:name)
  end

  test "a balance and a name change together" do
    call_tool(@loan, "balance" => 900, "name" => "Ana")

    @loan.reload
    assert_equal [ "Ana", 900 ], [ @loan.name, @loan.balance ]
  end

  test "a synced account takes no balance" do
    result = call_tool(accounts(:connected), "balance" => 1)

    assert_equal "linked_account", result[:error]
  end

  test "a read-only share cannot change the account" do
    result = Assistant::Function::UpdateAccount.new(users(:family_member)).call(
      "account_id" => accounts(:credit_card).id, "name" => "Mine"
    )

    assert_equal "not_found", result[:error]
    assert_equal "Credit Card", accounts(:credit_card).reload.name
  end

  test "a full-control share can change the account" do
    result = Assistant::Function::UpdateAccount.new(users(:family_member)).call(
      "account_id" => accounts(:depository).id, "name" => "Joint checking"
    )

    assert result[:success], result[:message]
  end

  test "changes a loan's terms as its edit form does" do
    loan = accounts(:loan)

    result = call_tool(loan, "terms" => { "interest_rate" => 4.25, "term_months" => 240 })

    assert result[:success], result[:message]
    loan.reload
    assert_equal [ 4.25, 240 ], [ loan.loan.interest_rate.to_f, loan.loan.term_months ]
    assert loan.loan.locked?(:interest_rate)
  end

  test "records a variable loan's rate changes" do
    loan = accounts(:loan)
    loan.loan.update!(rate_type: "variable", start_date: 2.years.ago.to_date)
    date = 1.month.ago.to_date.iso8601

    result = call_tool(loan, "terms" => { "rate_changes" => [ { "effective_date" => date, "rate" => 5.1 } ] })

    assert result[:success], result[:message]
    assert_equal({ date => "5.1" }, loan.loan.reload.variable_rate_schedule)
  end

  test "changes a credit card's terms" do
    card = accounts(:credit_card)

    result = call_tool(card, "terms" => { "apr" => 21.5, "minimum_payment" => 40 })

    assert result[:success], result[:message]
    card.reload
    assert_equal [ 21.5, 40 ], [ card.credit_card.apr.to_f, card.credit_card.minimum_payment.to_f ]
  end

  test "terms the form does not hold, or on another account type, are refused" do
    assert_equal "invalid_terms", call_tool(accounts(:credit_card), "terms" => { "interest_rate" => 3 })[:error]
    assert_equal "no_terms", call_tool(accounts(:depository), "terms" => { "apr" => 3 })[:error]
  end

  test "a term the model rejects saves nothing" do
    loan = accounts(:loan)

    result = call_tool(loan, "terms" => { "start_date" => (Date.current + 30).iso8601 }, "name" => "Renamed")

    assert_equal "update_failed", result[:error]
    assert_equal "Mortgage Loan", loan.reload.name
  end

  test "a blank name or no change is refused" do
    assert_equal "invalid_name", call_tool(@loan, "name" => " ")[:error]
    assert_equal "nothing_to_change", call_tool(@loan, {})[:error]
    assert_equal "invalid_balance", call_tool(@loan, "balance" => "lots")[:error]
  end

  private
    def call_tool(account, params)
      Assistant::Function::UpdateAccount.new(@user).call({ "account_id" => account.id }.merge(params))
    end
end

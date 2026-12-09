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

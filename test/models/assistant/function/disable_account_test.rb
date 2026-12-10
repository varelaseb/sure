require "test_helper"

class Assistant::Function::DisableAccountTest < ActiveSupport::TestCase
  test "disables the account and keeps its history" do
    account = accounts(:loan)
    entries = account.entries.count

    result = Assistant::Function::DisableAccount.new(users(:family_admin)).call("account_id" => account.id)

    assert result[:success]
    assert account.reload.disabled?
    assert_equal entries, account.entries.count
    assert_match(/enabled again/, result[:message])
  end

  test "an already disabled account is left as it is" do
    account = accounts(:loan)
    account.disable!

    result = Assistant::Function::DisableAccount.new(users(:family_admin)).call("account_id" => account.id)

    assert_equal [ true, false ], [ result[:success], result[:changed] ]
  end

  test "a read-only share cannot disable the account" do
    result = Assistant::Function::DisableAccount.new(users(:family_member)).call("account_id" => accounts(:credit_card).id)

    assert_equal "not_found", result[:error]
    assert accounts(:credit_card).reload.active?
  end
end

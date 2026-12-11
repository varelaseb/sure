require "test_helper"

class Assistant::FunctionProgressLabelsTest < ActiveSupport::TestCase
  UUID_PATTERN = /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i

  class BareFunction < Assistant::Function
    class << self
      def name = "bare_test_function"
      def description = "Test function with no progress label"
    end

    def call(_params = {}) = {}
  end

  setup do
    @user = users(:family_admin)
    @family = @user.family
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
  end

  test "base Assistant::Function returns nil for progress_label" do
    fn = BareFunction.new(@user)

    assert_nil fn.progress_label
    assert_nil fn.progress_label("anything" => "value")
  end

  test "every concrete Assistant::Function subclass overrides progress_label cleanly" do
    classes = all_concrete_function_classes
    registered = Assistant.function_classes(@user) | Assistant::PREVIEW_FUNCTION_CLASSES

    assert_empty registered - classes, "every registered tool must be a concrete Assistant::Function subclass"
    assert_operator classes.size, :>=, 60

    malformed_uuid = "not-a-uuid"
    missing_uuid = SecureRandom.uuid
    malformed_params = {
      "id" => missing_uuid,
      "account_id" => missing_uuid,
      "bill_id" => malformed_uuid,
      "goal_id" => 12345,
      "rule_id" => missing_uuid,
      "statement_id" => missing_uuid,
      "account_statement_id" => missing_uuid,
      "transaction_id" => missing_uuid,
      "transfer_id" => missing_uuid,
      "pdf_import_id" => missing_uuid,
      "name" => "{\"raw\":\"json\"}",
      "search" => missing_uuid,
      "query" => [ "nested" ],
      "month" => "not-a-month",
      "page" => "unknown_page",
      "from" => missing_uuid,
      "to" => 99,
      "conditions" => "bad",
      "actions" => [ 123 ],
      "proposals" => [ { "ticker" => missing_uuid } ],
      "account_ids" => [ missing_uuid ]
    }

    classes.each do |fn_class|
      assert_not_equal Assistant::Function, fn_class.instance_method(:progress_label).owner,
        "#{fn_class} must override progress_label"

      fn = fn_class.new(@user)

      [ {}, nil, malformed_params ].each do |params|
        label = fn.progress_label(params)

        assert_kind_of String, label, "#{fn.name} returned #{label.inspect} for #{params.inspect}"
        assert_not_empty label.strip, "#{fn.name} returned blank label for #{params.inspect}"
        refute_includes label, fn.name, "#{fn.name} leaked its internal tool name in #{label.inspect}"
        refute_match UUID_PATTERN, label, "#{fn.name} leaked a UUID in #{label.inspect}"
        refute_includes label, "{", "#{fn.name} leaked raw JSON in #{label.inspect}"
        refute_includes label, "}", "#{fn.name} leaked raw JSON in #{label.inspect}"
      end
    end
  end

  test "get_uncategorized_transactions labels generic and single-account lookups" do
    fn = Assistant::Function::GetUncategorizedTransactions.new(@user)
    account = accounts(:depository)

    assert_equal "Looking at uncategorized transactions", fn.progress_label({})
    assert_equal "Looking at uncategorized transactions in #{account.name}",
      fn.progress_label("account_ids" => [ account.id ])
    assert_equal "Looking at uncategorized transactions",
      fn.progress_label("account_ids" => [ account.id, accounts(:credit_card).id ])
  end

  test "rule tools name explicit names, merchant conditions, and saved rules" do
    merchant = FamilyMerchant.create!(family: @family, name: "Rappi")
    category = categories(:food_and_drink)

    create_fn = Assistant::Function::CreateRule.new(@user)
    assert_equal "Creating a rule", create_fn.progress_label({})
    assert_equal "Creating a rule for Rappi", create_fn.progress_label("name" => "Rappi")
    assert_equal "Creating a rule for Rappi", create_fn.progress_label(
      "conditions" => [ { "condition_type" => "transaction_name", "operator" => "like", "value" => "Rappi" } ],
      "actions" => [ { "action_type" => "set_transaction_category", "value" => category.id } ]
    )
    assert_equal "Creating a rule for Rappi", create_fn.progress_label(
      "conditions" => [ { "condition_type" => "transaction_merchant", "operator" => "=", "value" => merchant.id } ],
      "actions" => [ { "action_type" => "set_transaction_category", "value" => category.id } ]
    )
    assert_equal "Creating a rule for Rappi", create_fn.progress_label(
      "conditions" => [
        {
          "condition_type" => "compound",
          "operator" => "or",
          "sub_conditions" => [
            { "condition_type" => "transaction_name", "operator" => "like", "value" => "Rappi" }
          ]
        }
      ]
    )
    assert_equal "Creating a rule", create_fn.progress_label(
      "conditions" => [ { "condition_type" => "transaction_name", "operator" => "matches_regex", "value" => "^RAPPI.*$" } ]
    )

    preview_fn = Assistant::Function::PreviewRule.new(@user)
    assert_equal "Previewing a rule", preview_fn.progress_label({})
    assert_equal "Previewing a rule for Rappi", preview_fn.progress_label(
      "conditions" => [ { "condition_type" => "transaction_name", "operator" => "like", "value" => "Rappi" } ]
    )

    named_rule = @family.rules.create!(
      resource_type: "transaction",
      active: false,
      name: "Rappi",
      conditions_attributes: [ { condition_type: "transaction_name", operator: "like", value: "rappi" } ],
      actions_attributes: [ { action_type: "set_transaction_category", value: category.id } ]
    )
    unnamed_rule = @family.rules.create!(
      resource_type: "transaction",
      active: false,
      conditions_attributes: [ { condition_type: "transaction_merchant", operator: "=", value: merchant.id } ],
      actions_attributes: [ { action_type: "set_transaction_category", value: category.id } ]
    )

    get_fn = Assistant::Function::GetRules.new(@user)
    assert_equal "Checking your rules", get_fn.progress_label({})
    assert_equal "Checking rules for Rappi", get_fn.progress_label("search" => "Rappi")
    assert_equal "Checking rules for Rappi", get_fn.progress_label("rule_id" => named_rule.id)

    apply_fn = Assistant::Function::ApplyRule.new(@user)
    assert_equal "Applying the rule to transactions", apply_fn.progress_label({})
    assert_equal "Applying the rule for Rappi", apply_fn.progress_label("rule_id" => named_rule.id)
    assert_equal "Applying the rule for Rappi", apply_fn.progress_label("rule_id" => unnamed_rule.id)
  end

  test "account tools name accessible accounts and hide inaccessible or missing ones" do
    checking = @family.accounts.create!(
      name: "Chase Checking", balance: 500, currency: "USD", accountable: Depository.new, owner: @user
    )
    old_savings = @family.accounts.create!(
      name: "Old Savings", balance: 100, currency: "USD", accountable: Depository.new, owner: @user
    )

    update_fn = Assistant::Function::UpdateAccount.new(@user)
    assert_equal "Updating an account", update_fn.progress_label({})
    assert_equal "Updating the Chase Checking balance",
      update_fn.progress_label("account_id" => checking.id, "balance" => 750)
    assert_equal "Renaming Chase Checking",
      update_fn.progress_label("account_id" => checking.id, "name" => "Primary Checking")
    assert_equal "Updating Chase Checking",
      update_fn.progress_label("account_id" => checking.id, "balance" => 750, "name" => "Primary Checking")

    disable_fn = Assistant::Function::DisableAccount.new(@user)
    assert_equal "Disabling an account", disable_fn.progress_label({})
    assert_equal "Disabling Old Savings", disable_fn.progress_label("account_id" => old_savings.id)

    # Another family member without access to a private account must not see its name
    member = users(:family_member)
    assert_not Account.accessible_by(member).exists?(old_savings.id)
    assert_equal "Disabling an account",
      Assistant::Function::DisableAccount.new(member).progress_label("account_id" => old_savings.id)

    # Invalid or missing UUID never raises or leaks the UUID
    missing_id = SecureRandom.uuid
    label = disable_fn.progress_label("account_id" => missing_id)
    assert_equal "Disabling an account", label
    refute_includes label, missing_id
    assert_equal "Disabling an account", disable_fn.progress_label("account_id" => "bad-id")
  end

  test "bill tools name bills and income schedules" do
    create_fn = Assistant::Function::CreateBill.new(@user)
    assert_equal "Creating a bill", create_fn.progress_label({})
    assert_equal "Creating a bill for Netflix", create_fn.progress_label("name" => "Netflix")
    assert_equal "Adding income for Salary", create_fn.progress_label("name" => "Salary", "is_income" => true)
    assert_equal "Adding an income schedule", create_fn.progress_label("is_income" => true)

    bill = @family.recurring_transactions.create!(
      name: "Rent",
      account: accounts(:depository),
      amount: 1500,
      dedup_scope: "Rent-1500",
      currency: "USD",
      expected_day_of_month: Date.current.day,
      anchor_date: Date.current,
      last_occurrence_date: 1.month.ago.to_date,
      next_expected_date: Date.current,
      status: "active",
      bill_type: "bill",
      manual: true
    )

    update_fn = Assistant::Function::UpdateBill.new(@user)
    assert_equal "Updating a bill", update_fn.progress_label({})
    assert_equal "Updating the Rent bill", update_fn.progress_label("bill_id" => bill.id)
    assert_equal "Updating the Internet bill", update_fn.progress_label("bill_id" => SecureRandom.uuid, "name" => "Internet")
  end

  test "update_memory and get_page_link return clear user-facing labels" do
    memory_fn = Assistant::Function::UpdateMemory.new(@user)
    assert_equal "Updating your memory", memory_fn.progress_label({})
    assert_equal "Updating your memory", memory_fn.progress_label("document" => "other")
    assert_equal "Updating your Strategy memory", memory_fn.progress_label("document" => "strategy")

    link_fn = Assistant::Function::GetPageLink.new(@user)
    assert_equal "Preparing a link", link_fn.progress_label({})
    assert_equal "Linking to Transactions", link_fn.progress_label("page" => "transactions")
    assert_equal "Linking to Bills", link_fn.progress_label("page" => "bills")
    assert_equal "Linking to Forecast", link_fn.progress_label("page" => "cash_forecast")
    assert_equal "Preparing a link", link_fn.progress_label("page" => "not_a_real_page")
  end

  private
    def all_concrete_function_classes
      Rails.root.glob("app/models/assistant/function/*.rb").sort.each do |file|
        require_dependency file
      end

      Assistant::Function.descendants.select do |klass|
        Module.instance_method(:name).bind_call(klass)&.start_with?("Assistant::Function::")
      end
    end
end

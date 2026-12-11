require "test_helper"

class Goal::BackingMathCacheTest < ActiveSupport::TestCase
  setup do
    @family = families(:empty)
    @account = Account.create!(
      family: @family,
      accountable: Depository.new,
      name: "Goal Savings",
      currency: "USD",
      balance: 5_000
    )
    @goal = @family.goals.create!(
      name: "Vacation",
      target_amount: 10_000,
      currency: "USD",
      target_date: 6.months.from_now.to_date
    ) do |g|
      g.goal_accounts.build(account: @account, allocated_amount: 3_000)
    end

    @memory_store = ActiveSupport::Cache::MemoryStore.new
    Rails.stubs(:cache).returns(@memory_store)
  end

  test "inject_backing_math! caches Entry Sum and Balance Sum across warm calls" do
    first_queries = record_sql { Goal.prepared_for(@family) }
    assert_operator first_queries.count { |sql| sql.include?('SUM("entries"."amount")') }, :>=, 1
    assert_operator first_queries.count { |sql| sql.include?("SUM(balances.net_market_flows)") }, :>=, 1

    second_queries = record_sql { Goal.prepared_for(@family) }
    assert_equal 0, second_queries.count { |sql| sql.include?('SUM("entries"."amount")') }
    assert_equal 0, second_queries.count { |sql| sql.include?("SUM(balances.net_market_flows)") }
  end

  test "inject_backing_math! invalidates immediately when a linked account entry changes" do
    initial_pace = Goal.prepared_for(@family).first.pace

    Entry.create!(
      account: @account,
      entryable: Transaction.new,
      date: Date.current,
      name: "Deposit",
      amount: -900,
      currency: "USD"
    )

    updated_pace = Goal.prepared_for(@family).first.pace
    assert_equal initial_pace + 300, updated_pace
  end

  test "inject_backing_math! invalidates immediately when a goal allocation or state changes" do
    assert_equal 3_000, Goal.prepared_for(@family).first.current_balance

    other = @family.goals.create!(name: "Whole Pot", target_amount: 10_000, currency: "USD") do |g|
      g.goal_accounts.build(account: @account, allocated_amount: nil)
    end
    assert_equal 2_000, Goal.prepared_for(@family).find { |g| g.id == other.id }.current_balance

    @goal.archive!
    assert_equal 5_000, Goal.prepared_for(@family).find { |g| g.id == other.id }.current_balance
  end

  test "inject_backing_math! invalidates immediately when a linked account balance changes" do
    @goal.update!(progress_basis: "contributions")
    assert_equal 3_000, Goal.prepared_for(@family).first.current_balance

    Balance.create!(
      account: @account,
      date: Date.current,
      currency: "USD",
      balance: 5_000,
      net_market_flows: 4_000
    )

    assert_equal 1_000, Goal.prepared_for(@family).first.current_balance
  end

  test "include_pace: false skips pace and balance_pace queries" do
    Goal.expects(:pace_for).never
    Goal.expects(:balance_pace_for).never

    goals = Goal.prepared_for(@family, include_pace: false)
    assert_equal 3_000, goals.first.backing_within([ @account.id ], currency: "USD")
  end

  private
    def record_sql(&block)
      sqls = []
      ActiveSupport::Notifications.subscribed(->(*, payload) { sqls << payload[:sql] unless payload[:cached] }, "sql.active_record", &block)
      sqls
    end
end

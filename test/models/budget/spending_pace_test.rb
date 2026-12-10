require "test_helper"

# Budget#pace and BudgetCategory#pace over real entries and bills
# (docs/specs/spending-pace.spec.html). September 2026 starts on a Tuesday
# and has 30 days: weeks Sep 1-6, 7-13 and 14-20 by the 16th.
class Budget::SpendingPaceTest < ActiveSupport::TestCase
  include EntriesTestHelper

  TODAY = Date.new(2026, 9, 16)

  setup do
    @family = families(:empty)
    @account = @family.accounts.create!(name: "Checking", currency: "USD", balance: 0, accountable: Depository.new)
    @food = @family.categories.create!(name: "Pace food", color: "#101010", lucide_icon: "circle")
    @home = @family.categories.create!(name: "Pace home", color: "#202020", lucide_icon: "circle")
    @budget = @family.budgets.create!(start_date: TODAY.beginning_of_month, end_date: TODAY.end_of_month,
                                      budgeted_spending: 3_000, expected_income: 4_000, currency: "USD")
    @food_line = @budget.budget_categories.create!(category: @food, budgeted_spending: 1_400, currency: "USD")
    @home_line = @budget.budget_categories.create!(category: @home, budgeted_spending: 1_600, currency: "USD")
  end

  test "rent paid on the first never reads as overspending" do
    travel_to TODAY do
      pay_bill(create_bill(category: @home, amount: 900, name: "Rent", account: @account), date: TODAY.change(day: 1))
      spend(@food, 3 => 300, 9 => 400, 15 => 100)

      pace = Budget.find(@budget.id).pace
      assert_equal 2_100, pace.flexible_budget
      assert_equal 800, pace.spent
      assert_equal "on_pace", pace.verdict
    end
  end

  test "bills still due come out of the budget after bills too" do
    travel_to TODAY do
      expect_bill(create_bill(category: @home, amount: 200, name: "Power", account: @account), due_on: TODAY.change(day: 25))

      assert_equal 2_800, Budget.find(@budget.id).pace.flexible_budget
    end
  end

  test "bills still due count only up to what their line's budget leaves" do
    travel_to TODAY do
      treats = @family.categories.create!(name: "Pace treats", color: "#303030", lucide_icon: "circle", parent: @food)
      @budget.budget_categories.create!(category: treats, budgeted_spending: 0, currency: "USD")
      # The whole budget is allocated, so an uncategorized bill has no line to come out of.
      uncategorized = @family.recurring_transactions.create!(
        name: "Unplanned", account: @account, amount: 5_000, currency: "USD", bill_type: "bill",
        expected_day_of_month: 20, anchor_date: Date.current, last_occurrence_date: Date.current,
        next_expected_date: Date.current, status: "active", manual: true
      )
      uncategorized.recurring_occurrences.destroy_all
      expect_bill(uncategorized, due_on: TODAY.change(day: 20))
      expect_bill(create_bill(category: @home, amount: 2_000, name: "Big", account: @account), due_on: TODAY.change(day: 25))
      expect_bill(create_bill(category: treats, amount: 100, name: "Box", account: @account), due_on: TODAY.change(day: 25))
      spend(@food, 3 => 200)

      budget = Budget.find(@budget.id)
      food = budget.budget_categories.find { |bc| bc.category_id == @food.id }
      home = budget.budget_categories.find { |bc| bc.category_id == @home.id }

      assert_equal 1_300, food.pace.flexible_budget, "a subcategory's bill comes out of its parent's line"
      assert_equal 0, home.pace.flexible_budget, "a line's bills count up to its budget"
      assert_equal 1_300, budget.pace.flexible_budget
      assert_equal "on_pace", budget.pace.verdict
    end
  end

  test "spending past this week's allowance reads behind" do
    travel_to TODAY.change(day: 9) do
      # A week's share is 700; week one spends its 600, week two one and a half shares past it.
      spend(@food, 3 => 600, 8 => 1_750)

      pace = Budget.find(@budget.id).pace
      assert_equal "slow_down", pace.verdict
      assert_equal 2, pace.weeks_behind
    end
  end

  test "amounts in another currency count at the value Sure converts them at" do
    @family.update!(currency: "CAD")
    @budget.update!(currency: "CAD")
    pesos = @family.accounts.create!(name: "Bogota", currency: "COP", balance: 0, accountable: Depository.new)
    ExchangeRate.create!(from_currency: "COP", to_currency: "CAD", date: TODAY.change(day: 15), rate: 0.0003)

    travel_to TODAY do
      create_transaction(category: @food, account: pesos, amount: 400_000, currency: "COP", date: TODAY.change(day: 15))

      pace = Budget.find(@budget.id).pace
      converted = 400_000 * ExchangeRate.sure_rate(BigDecimal("0.0003"), from: "COP", to: "CAD")
      assert_in_delta converted, pace.spent, 0.01
      assert_in_delta converted, pace.this_week.spent, 0.01
    end
  end

  test "each budgeted line has its own pace over its own budget less its own bills" do
    travel_to TODAY do
      pay_bill(create_bill(category: @home, amount: 900, name: "Rent", account: @account), date: TODAY.change(day: 1))
      spend(@food, 15 => 2_000)

      budget = Budget.find(@budget.id)
      food = budget.budget_categories.find { |bc| bc.category_id == @food.id }
      home = budget.budget_categories.find { |bc| bc.category_id == @home.id }

      assert_equal "over_budget", food.pace.verdict
      assert_equal 700, home.pace.flexible_budget
      assert_equal "on_pace", home.pace.verdict
      assert_equal [ food, home ].to_set, budget.category_paces.keys.to_set
    end
  end

  test "no budgeted spending gives no pace" do
    @budget.update!(budgeted_spending: 0)

    assert_nil Budget.find(@budget.id).pace
  end

  test "a record is kept each time the month's or a line's verdict changes" do
    travel_to TODAY do
      Budget.find(@budget.id).record_pace_verdicts!
      assert_equal %w[on_pace], @budget.pace_verdicts.for_month.pluck(:verdict)

      Budget.find(@budget.id).record_pace_verdicts!
      assert_equal 1, @budget.pace_verdicts.for_month.count, "an unchanged verdict keeps no new record"

      spend(@food, 15 => 1_750)
      travel 1.hour
      Budget.find(@budget.id).record_pace_verdicts!

      month = @budget.pace_verdicts.for_month.order(:created_at).last
      assert_equal "slow_down", month.verdict
      assert_equal TODAY.beginning_of_week(:monday), month.week_start_date
      assert_equal 1_050, month.behind
      assert_equal 2, month.weeks_behind
      assert_equal @family.id, month.family_id

      food = @budget.pace_verdicts.where(category: @food).order(:created_at).pluck(:verdict)
      assert_equal %w[on_pace over_budget], food
    end
  end

  test "the income line shows only when budgeted spending is past expected income" do
    assert_nil @budget.budgeted_over_expected_income_money

    @budget.update!(expected_income: 2_460)
    assert_equal Money.new(540, "USD"), @budget.budgeted_over_expected_income_money
  end

  private
    def spend(category, amounts_by_day)
      amounts_by_day.each do |day, amount|
        create_transaction(category: category, account: @account, amount: amount, date: TODAY.change(day: day))
      end
    end
end

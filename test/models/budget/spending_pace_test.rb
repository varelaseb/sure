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

  # acceptance-unbudgeted-bill
  test "an uncategorized bill past a fully allocated budget stays out of pace, paid or still due" do
    travel_to TODAY.change(day: 20) do
      unplanned = @family.recurring_transactions.create!(
        name: "Unplanned", account: @account, amount: 5_000, currency: "USD", bill_type: "bill",
        expected_day_of_month: 20, anchor_date: Date.current, last_occurrence_date: Date.current,
        next_expected_date: Date.current, status: "active", manual: true
      )
      unplanned.recurring_occurrences.destroy_all
      due = expect_bill(unplanned, due_on: Date.current)
      spend(@food, 3 => 300, 9 => 400, 15 => 300)

      before = Budget.find(@budget.id).pace
      assert_equal 3_000, before.flexible_budget
      assert_equal "on_pace", before.verdict

      settle(due, date: Date.current)
      after = Budget.find(@budget.id).pace
      assert_equal [ before.flexible_budget, before.spent, before.verdict ], [ after.flexible_budget, after.spent, after.verdict ]
    end
  end

  test "a bill bigger than its line takes that line's whole budget and no more, paid or still due" do
    travel_to TODAY.change(day: 20) do
      due = expect_bill(create_bill(category: @home, amount: 2_000, name: "Big", account: @account), due_on: Date.current)

      reads = -> {
        budget = Budget.find(@budget.id)
        home = budget.budget_categories.find { |bc| bc.category_id == @home.id }
        [ budget.pace.flexible_budget, budget.pace.spent, home.pace.flexible_budget ]
      }
      before = reads.call
      assert_equal [ 1_400, 0, 0 ], before

      settle(due, date: Date.current)
      assert_equal before, reads.call
    end
  end

  test "a subcategory's bills come out of its parent's line up to that line's budget" do
    travel_to TODAY do
      treats = @family.categories.create!(name: "Pace treats", color: "#303030", lucide_icon: "circle", parent: @food)
      @budget.budget_categories.create!(category: treats, budgeted_spending: 0, currency: "USD")
      pay_bill(create_bill(category: @food, amount: 1_350, name: "Groceries box", account: @account), date: TODAY.change(day: 1))
      expect_bill(create_bill(category: treats, amount: 100, name: "Box", account: @account), due_on: TODAY.change(day: 25))

      budget = Budget.find(@budget.id)
      food = budget.budget_categories.find { |bc| bc.category_id == @food.id }

      assert_equal 0, food.pace.flexible_budget
      assert_equal 1_600, budget.pace.flexible_budget
    end
  end

  # acceptance-debt-payment-out
  test "a loan payment past a week's share stays out of pace" do
    loan = @family.accounts.create!(name: "Car loan", currency: "USD", balance: 10_000, accountable: Loan.new)

    travel_to TODAY do
      transfer(to: loan, amount: 900, day: 2)
      spend(@food, 3 => 300, 9 => 400, 15 => 100)

      budget = Budget.find(@budget.id)
      assert_equal 1_700, budget.actual_spending, "Budgets still counts the payment"
      assert_equal [ 3_000, 800, "on_pace" ], [ budget.pace.flexible_budget, budget.pace.spent, budget.pace.verdict ]
    end
  end

  test "money toward a debt a line budgets for comes out of that line's budget as paid" do
    loan = @family.accounts.create!(name: "Car loan", currency: "USD", balance: 10_000, accountable: Loan.new)

    travel_to TODAY do
      transfer(to: loan, amount: 1_000, day: 2, category: @home)

      budget = Budget.find(@budget.id)
      home = budget.budget_categories.find { |bc| bc.category_id == @home.id }
      assert_equal [ 600, 0 ], [ home.pace.flexible_budget, home.pace.spent ]
      assert_equal [ 2_000, 0 ], [ budget.pace.flexible_budget, budget.pace.spent ]
    end
  end

  # acceptance-goal-money-out
  test "money into an account an active or paused goal links stays out of pace" do
    @family.update!(investment_contributions_as_spending: true)
    brokerage = @family.accounts.create!(name: "Brokerage", currency: "USD", balance: 0, accountable: Investment.new)
    goal = @family.goals.create!(name: "House", target_amount: 50_000, currency: "USD") { |g| g.goal_accounts.build(account: brokerage) }

    travel_to TODAY do
      transfer(to: brokerage, amount: 1_000, day: 2)
      spend(@food, 3 => 300, 9 => 400, 15 => 100)

      pace = Budget.find(@budget.id).pace
      assert_equal [ 800, "on_pace" ], [ pace.spent, pace.verdict ]

      goal.update_columns(state: "paused")
      assert_equal 800, Budget.find(@budget.id).pace.spent

      goal.update_columns(state: "completed")
      assert_equal 1_800, Budget.find(@budget.id).pace.spent, "a completed goal links no account"
    end
  end

  test "a bill paid toward a debt counts once" do
    loan = @family.accounts.create!(name: "Mortgage", currency: "USD", balance: 100_000, accountable: Loan.new)

    travel_to TODAY do
      payment = transfer(to: loan, amount: 900, day: 1, category: @home)
      bill = create_bill(category: @home, amount: 900, name: "Mortgage", account: @account)
      occurrence = bill.recurring_occurrences.create!(
        family: @family, original_due_on: payment.date, due_on: payment.date, currency: "USD",
        expected_amount: 900, status: "paid", closed_at: Time.current, closed_source: "auto"
      )
      occurrence.allocations.create!(entry: payment, allocated_amount: 900, currency: "USD", source: "auto_matched")

      budget = Budget.find(@budget.id)
      home = budget.budget_categories.find { |bc| bc.category_id == @home.id }
      assert_equal [ 700, 0 ], [ home.pace.flexible_budget, home.pace.spent ]
      assert_equal [ 2_100, 0 ], [ budget.pace.flexible_budget, budget.pace.spent ]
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

    # A transfer from checking into `to`, as the app makes one; its paying entry.
    def transfer(to:, amount:, day:, category: nil)
      created = Transfer::Creator.new(family: @family, source_account_id: @account.id, destination_account_id: to.id,
                                      date: TODAY.change(day: day), amount: amount).create
      created.outflow_transaction.update!(category: category) if category
      created.outflow_transaction.entry
    end

    # Pays an occurrence still due, as matching its payment does.
    def settle(occurrence, date:)
      bill = occurrence.recurring_transaction
      entry = create_transaction(category: bill.category, account: bill.account, amount: occurrence.expected_amount, date: date, name: "#{bill.name} #{date}")
      occurrence.update!(status: "paid", closed_at: Time.current, closed_source: "auto")
      occurrence.allocations.create!(entry: entry, allocated_amount: occurrence.expected_amount, currency: occurrence.currency, source: "auto_matched")
    end
end

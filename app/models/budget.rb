class Budget < ApplicationRecord
  include Monetizable

  PARAM_DATE_FORMAT = "%b-%Y"

  attr_accessor :current_user
  attr_writer :valid_budget_date_range

  # Overrides the account scope `income_statement` would otherwise infer.
  # Budget::RolloverCalculator sets it on the household chain: the carry it
  # stores is one shared row, so it must not be computed through whichever
  # viewer's account access happened to trigger the recompute.
  attr_writer :income_statement_accounts

  belongs_to :family
  belongs_to :user, optional: true

  has_many :budget_categories, -> { includes(:category) }, dependent: :destroy, inverse_of: :budget
  has_many :pace_verdicts, dependent: :delete_all

  validates :start_date, :end_date, presence: true
  validates :start_date, :end_date, uniqueness: { scope: [ :family_id, :user_id ] }

  monetize :available_cash, :earmarked_for_goals, :due_before_payday, :free_cash
  monetize :budgeted_spending, :allocated_spending,
           :actual_spending, :available_to_spend, :available_to_allocate,
           :estimated_spending, :estimated_income, :actual_income, :remaining_expected_income,
           :total_rolled_over

  class << self
    # The owners whose budgets `user` can read, as `user_id` values: nil (the
    # household budget), the user's own personal budget and every owner who
    # granted them a BudgetShare, read-only or read-write. viewable_by? is the
    # same rule for one budget.
    def visible_owner_ids(user)
      [ nil, user.id, *BudgetShare.where(viewer_id: user.id).pluck(:owner_id) ]
    end

    # The family budget with this id that `user` can read, set to scope its rows
    # by what they can see; nil when there is none.
    def find_viewable(id, user:)
      user.family.budgets.where(user_id: visible_owner_ids(user)).find_by(id:)&.tap { |budget| budget.current_user = user }
    end

    def date_to_param(date)
      date.strftime(PARAM_DATE_FORMAT).downcase
    end

    def param_to_date(param, family: nil)
      base_date = Date.strptime(param, PARAM_DATE_FORMAT)
      if family&.uses_custom_month_start?
        Date.new(base_date.year, base_date.month, family.month_start_day)
      else
        base_date.beginning_of_month
      end
    end

    def valid_budget_date_range(family)
      oldest_valid_budget_date(family).to_date..latest_valid_budget_start_date(family).to_date
    end

    def budget_date_valid?(date, family:, valid_range: nil)
      budget_start, _ = period_for(date, family: family)
      (valid_range || valid_budget_date_range(family)).cover?(budget_start.to_date)
    end

    def period_for(date, family:)
      if family.uses_custom_month_start?
        [ family.custom_month_start_for(date), family.custom_month_end_for(date) ]
      else
        [ date.beginning_of_month, date.end_of_month ]
      end
    end

    # `household: true` explicitly requests the shared household budget
    # (user_id NULL) regardless of `user:` — this is what lets a household
    # budget and personal budgets coexist once `family.personal_budgets?` is
    # on. Without it, `user:` resolves to that user's personal budget when
    # personal_budgets is on, or the shared budget otherwise (unchanged
    # behavior for families that never turned personal budgets on).
    #
    # Returns nil if the household budget was explicitly requested but the
    # family opted out of it via `household_budget_enabled?`.
    def find_or_bootstrap(family, start_date:, user: nil, household: false)
      valid_range = valid_budget_date_range(family)
      return nil unless budget_date_valid?(start_date, family: family, valid_range: valid_range)
      return nil if household && family.personal_budgets? && !family.household_budget_enabled?

      Budget.transaction do
        budget_start, budget_end = period_for(start_date, family: family)
        owner = owner_for(family, user: user, household: household)

        budget = Budget.find_or_create_by!(
          family: family,
          start_date: budget_start,
          end_date: budget_end,
          user: owner
        ) do |b|
          b.currency = family.currency
        end

        budget.current_user = user
        budget.valid_budget_date_range = valid_range
        budget.sync_budget_categories

        Budget::RolloverCalculator.new(family: family, user: owner).recompute!

        budget
      end
    end

    # The budget find_or_bootstrap would return, if it already exists, read
    # without writing a budget, budget line or rollover: for pages that only
    # read one, like Reports. Read as `user`, as find_or_bootstrap does, so a
    # household budget never falls back to every account when Current.user is
    # unset (the assistant runs in a job).
    def find_existing(family, start_date:, user: nil)
      budget_start, budget_end = period_for(start_date, family: family)
      family.budgets
        .find_by(start_date: budget_start, end_date: budget_end, user: owner_for(family, user: user, household: false))
        &.tap { |budget| budget.current_user = user }
    end

    # The budget's user_id: nil for the household budget, else `user`'s own.
    def owner_for(family, user:, household: false)
      (household || !family.personal_budgets?) ? nil : user
    end

    private
      def oldest_valid_budget_date(family)
        two_years_ago = 2.years.ago.beginning_of_month
        oldest_entry_date = family.oldest_entry_date.beginning_of_month
        [ two_years_ago, oldest_entry_date ].min
      end

      def latest_valid_budget_start_date(family)
        if family.uses_custom_month_start?
          family.current_custom_month_period.start_date + 2.years
        else
          Date.current.beginning_of_month + 2.years
        end
      end
  end

  def period
    Period.custom(start_date: start_date, end_date: end_date)
  end

  def to_param
    self.class.date_to_param(start_date)
  end

  def sync_budget_categories
    # Category changes can leave the association memoized before this sync runs.
    current_categories_by_id = family.categories.reload.index_by(&:id)
    current_category_ids = current_categories_by_id.keys.to_set
    existing_budget_category_ids = budget_categories.pluck(:category_id).to_set
    categories_to_add = current_category_ids - existing_budget_category_ids
    categories_to_remove = existing_budget_category_ids - current_category_ids

    # Create missing categories
    inherited_rollover = inherited_rollover_flags(categories_to_add)

    categories_to_add.each do |category_id|
      budget_categories.create!(
        category: current_categories_by_id.fetch(category_id),
        budgeted_spending: 0,
        currency: family.currency,
        rollover_enabled: inherited_rollover.fetch(category_id, false)
      )
    end

    # Remove old categories
    budget_categories.where(category_id: categories_to_remove).destroy_all if categories_to_remove.any?
  end

  # Rollover is a standing choice about an envelope, not about one month: a
  # user who switches it on for Vacations expects it to keep going, and a
  # month bootstrapped with the flag off would silently break the chain. New
  # rows therefore inherit it from the last initialized budget of the same
  # owner -- the same chain the carry itself walks. Turning it off on a given
  # month still overrides it from there on.
  def inherited_rollover_flags(category_ids)
    return {} if category_ids.empty?

    source = most_recent_initialized_budget
    return {} unless source

    source.budget_categories
      .where(category_id: category_ids, rollover_enabled: true)
      .each_with_object({}) { |bc, flags| flags[bc.category_id] = true }
  end

  def uncategorized_budget_category
    budget_categories.uncategorized.tap do |bc|
      bc.budgeted_spending = [ available_to_allocate, 0 ].max
      bc.currency = family.currency
    end
  end

  # Personal budgets only ever reflect the owner's own accounts, regardless
  # of who's viewing (a shared read-only/read-write viewer sees the owner's
  # numbers, not their own accessible accounts). The household budget keeps
  # the pre-personal-budgets behavior: whatever the requesting viewer can
  # see, since it has no single owner to scope by.
  def transactions
    scope = family.transactions.visible.in_period(period)

    if user_id.present?
      scope = scope.joins(:entry).where(entries: { account_id: family.accounts.where(owner_id: user_id).included_in_reports.select(:id) })
    elsif current_user
      scope = scope.joins(:entry).where(entries: { account_id: family.accounts.accessible_by(current_user).included_in_reports.select(:id) })
    end

    scope
  end

  # Drill-down rows use the same eligibility and account scope as the totals.
  def reportable_transactions
    income_statement.reportable_transactions(period:)
  end

  # The accounts reportable_transactions counts for this viewer; nil means all.
  def reporting_account_ids
    income_statement.included_account_ids
  end

  # --- Cash on hand, next to the plan ---
  #
  # DELIBERATELY OUTSIDE the allocation arithmetic. `budgeted_spending`,
  # `allocated_spending` and `available_to_allocate` keep their exact meaning:
  # they answer "what did I plan to spend, and how much of it have I
  # distributed". These three answer a different question — "what do I actually
  # have" — and mixing the two is how a budget stops being readable. A page
  # showing "expected income 3,000" beside "really free 1,600" leaves the user
  # unsure which number drives the split.
  #
  # This is the whole of the compromise: the plan stays a forecast, and the
  # cash is shown beside it rather than folded into it.

  # Liquidity only. Cash held inside investment accounts (Account#cash_balance)
  # is deliberately out: it is not money available to this month's budget.
  #
  # Scoped like #transactions — a personal budget sees only its owner's
  # accounts, the household one what the viewer can see — because a figure
  # labelled "available" must mean available to the person reading it.
  def cash_accounts
    for_reader(family_cash_accounts)
  end

  # The accounts this panel covers, cash_accounts plus the credit cards and
  # loans scoped the same way, which a bill's payment may pay down.
  def bill_accounts
    for_reader(family_cash_accounts.or(family.accounts.visible.where(accountable_type: %w[CreditCard Loan])))
  end

  def available_cash
    @available_cash ||= begin
      @missing_cash_currencies = Set.new
      cash_accounts.sum(0.to_d) do |account|
        convert_to_budget_currency(account.balance_at(value), account.currency, unconverted: @missing_cash_currencies)
      end
    end
  end

  # What goals have already spoken for, out of THE SAME accounts. Restricting
  # to `cash_accounts` is the point: Goal::FUNDABLE_ACCOUNT_TYPES also includes
  # Investment, and subtracting an earmark held on a brokerage account from a
  # cash figure that never counted it would show a "really free" amount that is
  # too low — or negative — with nothing on the page to explain why.
  #
  # Built from the shared pool rather than summing allocated_amount, because a
  # whole-account link reserves no fixed slice and would otherwise count as
  # zero while actually claiming the remainder.
  def earmarked_for_goals
    @earmarked_for_goals ||= begin
      ids = cash_accounts.map(&:id)

      if ids.empty?
        0.to_d
      else
        # Converted per goal. `available_cash` converts each account balance
        # into the budget currency, so summing backings in their own would
        # subtract euros from dollars: a fully earmarked EUR 1,000 account in
        # a USD budget would read 1,200 available, 1,000 earmarked and 200
        # free, when none of it is free.
        # Only backing totals are needed here, so skip goal pace math and load
        # only non-released goals linked to these cash accounts.
        goals = family.goals
                      .where.not(state: Goal::RELEASED_STATES)
                      .joins(:goal_accounts)
                      .where(goal_accounts: { account_id: ids })
                      .distinct
                      .includes(:goal_accounts, :linked_accounts)
                      .to_a

        if goals.empty?
          0.to_d
        else
          Goal.inject_backing_math!(goals, family, include_pace: false)
          goals.sum { |goal| goal.backing_within(ids, currency: currency) }
        end
      end
    end
  end

  # Currencies whose balances available_cash left out for want of a rate.
  def missing_cash_currencies
    available_cash
    @missing_cash_currencies
  end

  # Bills on bill_accounts still owed before the next declared payday, or
  # by the end of today's budget period with no income declared. Always
  # today's, so every budget month reads the same cash and the same bills.
  #
  # nil when a bill's currency has no rate: unlike a balance, a bill left out
  # would make free cash look larger than it is.
  def due_before_payday
    return @due_before_payday if defined?(@due_before_payday)

    @uncounted_bill_currencies = Set.new
    @due_before_payday =
      if paycheck_planner.nil?
        0.to_d
      else
        _, period_end = Budget.period_for(Date.current, family: family)

        bills = paycheck_planner.bills_due_before_next_payday(through: period_end, paid_from: cash_accounts, within: bill_accounts)
        # A bill naming no account is no one member's to pay.
        bills = bills.select { |occurrence| occurrence.recurring_transaction.attributes.values_at("account_id", "destination_account_id", "debt_account_id").any? } if user_id.present?

        total = bills.sum(0.to_d) do |occurrence|
          convert_to_budget_currency(occurrence.remaining_amount, occurrence.currency, unconverted: @uncounted_bill_currencies)
        end
        total if @uncounted_bill_currencies.empty?
      end
  end

  # Currencies of bills due_before_payday could not count for want of a rate.
  def uncounted_bill_currencies
    due_before_payday
    @uncounted_bill_currencies
  end

  # False when due_before_payday falls back to the end of the budget period.
  def payday_declared?
    paycheck_planner.present? && paycheck_planner.next_income_by_series.any?
  end

  # nil while due_before_payday is unknown.
  def free_cash
    return if due_before_payday.nil?

    [ available_cash - earmarked_for_goals - due_before_payday, 0 ].max
  end

  def name
    if family.uses_custom_month_start?
      I18n.t(
        "budgets.name.custom_range",
        start: I18n.l(start_date, format: :short),
        end_date: I18n.l(end_date, format: :long)
      )
    else
      I18n.t("budgets.name.month_year", month: I18n.l(start_date, format: :month_year))
    end
  end

  def initialized?
    budgeted_spending.present?
  end

  # The household budget (user_id nil) is visible/editable by every family
  # member, matching pre-personal_budgets behavior. A personal budget is
  # only visible/editable by its owner, or by someone the owner shared it
  # with via BudgetShare. Budget.visible_owner_ids is the same rule as a list.
  def viewable_by?(user)
    return true if user_id.nil?
    return true if user_id == user.id

    BudgetShare.exists?(owner_id: user_id, viewer_id: user.id)
  end

  def editable_by?(user)
    return true if user_id.nil?
    return true if user_id == user.id

    BudgetShare.exists?(owner_id: user_id, viewer_id: user.id, permission: "read_write")
  end

  def most_recent_initialized_budget
    family.budgets
      .includes(:budget_categories)
      .where("start_date < ?", start_date)
      .where.not(budgeted_spending: nil)
      .where(user_id: user_id)
      .order(start_date: :desc)
      .first
  end

  def copy_from!(source_budget)
    raise ArgumentError, "source budget must belong to the same family" unless source_budget.family_id == family_id
    raise ArgumentError, "source budget must belong to the same user" unless source_budget.user_id == user_id
    raise ArgumentError, "source budget must precede target budget" unless source_budget.start_date < start_date

    Budget.transaction do
      update!(
        budgeted_spending: source_budget.budgeted_spending,
        expected_income: source_budget.expected_income
      )

      target_by_category = budget_categories.index_by(&:category_id)

      source_budget.budget_categories.each do |source_bc|
        target_bc = target_by_category[source_bc.category_id]
        next unless target_bc

        # The toggle is a preference and travels with the copy; the amount
        # is derived state that only Budget::RolloverCalculator may write.
        target_bc.update!(
          budgeted_spending: source_bc.budgeted_spending,
          rollover_enabled: source_bc.rollover_enabled
        )
      end

      # Copying the toggle changes what the chain should hold, and this runs
      # after find_or_bootstrap already recomputed it. Recompute again so the
      # target doesn't sit on a zero carry until the next page load.
      Budget::RolloverCalculator.new(family: family, user: user).recompute!
    end
  end

  def income_category_totals
    net_totals.net_income_categories.reject { |ct| ct.total.zero? }.sort_by(&:weight).reverse
  end

  def expense_category_totals
    net_totals.net_expense_categories.reject { |ct| ct.total.zero? }.sort_by(&:weight).reverse
  end

  def current?
    if family.uses_custom_month_start?
      current_period = family.current_custom_month_period
      start_date == current_period.start_date && end_date == current_period.end_date
    else
      start_date == Date.current.beginning_of_month && end_date == Date.current.end_of_month
    end
  end

  # Whole days from today through the period's last day (today counts).
  # 0 once the period is over. Also feeds
  # BudgetCategory#suggested_daily_spending's per-day split.
  def days_remaining
    [ (end_date - Date.current).to_i + 1, 0 ].max
  end

  # Biggest parent categories by what's actually been spent this period,
  # falling back to allocation size early in the month before spending
  # lands. Categories with neither spend nor an allocation are noise in a
  # summary. (The budget_categories association preloads :category.)
  def top_spending_categories(limit: 4)
    budget_categories
      .reject(&:subcategory?)
      .reject { |bc| bc.actual_spending.to_d.zero? && bc.budgeted_spending.to_d.zero? }
      .sort_by { |bc| [ -bc.actual_spending.to_d, -bc.budgeted_spending.to_d ] }
      .first(limit)
  end

  def previous_budget_param
    previous_date = start_date - 1.month
    return nil unless self.class.budget_date_valid?(previous_date, family: family, valid_range: valid_budget_date_range)

    self.class.date_to_param(previous_date)
  end

  def next_budget_param
    next_date = start_date + 1.month
    return nil unless self.class.budget_date_valid?(next_date, family: family, valid_range: valid_budget_date_range)

    self.class.date_to_param(next_date)
  end

  def to_donut_segments_json
    unused_segment_id = "unused"

    # Continuous gray segment for empty budgets
    return [ { color: "var(--budget-unallocated-fill)", amount: 1, id: unused_segment_id } ] unless allocations_valid?

    segments = donut_budget_categories.map do |bc|
      { color: bc.category.color, amount: budget_category_actual_spending(bc), id: bc.id }
    end

    if available_to_spend.positive?
      segments.push({ color: "var(--budget-unallocated-fill)", amount: available_to_spend, id: unused_segment_id })
    end

    segments
  end

  def donut_budget_categories
    categories = budget_categories.reject(&:subcategory?).to_a
    uncategorized = uncategorized_budget_category

    if budget_category_actual_spending(uncategorized).positive?
      categories << uncategorized
    end

    categories
  end

  # =============================================================================
  # Actuals: How much user has spent on each budget category
  # =============================================================================
  def estimated_spending
    income_statement.median_expense(interval: "month")
  end

  def actual_spending
    net_totals.total_net_expense
  end

  # actual_spending at each value, as DS::ValuePair takes it.
  def actual_spending_values
    income_statement.at_each_value { |statement| Money.new(statement.net_category_totals(period: period).total_net_expense, currency) }
  end

  def budget_category_actual_spending(budget_category)
    actual_spending_for(category_key(budget_category))
  end

  # budget_category_actual_spending at each value, as DS::ValuePair takes it.
  def budget_category_actual_spending_values(budget_category)
    key = category_key(budget_category)
    income_statement.at_each_value { |statement| Money.new(actual_spending_for(key, statement: statement), currency) }
  end

  # Which of a converted amount's two values every figure reads
  # (ExchangeRate.sure_rate): the viewer's primary value unless set.
  # Budget::RolloverCalculator sets it, working out the carry it stores at
  # each value, so the stored figure never depends on who triggered it.
  attr_writer :value

  def value
    @value || ExchangeRate.primary_value_of(current_user)
  end

  # The part of budget_category_actual_spending that paid bills. Gross of
  # refunds, which actual spending nets: a refund lowers the spending outside
  # bills, which errs towards fewer warnings.
  def budget_category_bills_paid(budget_category)
    bills_paid_for(category_key(budget_category))
  end

  # Open bill occurrences due in this period, by category id, loaded once so
  # each BudgetCategory#bills_reserved reads its slice instead of querying.
  def open_bill_occurrences_by_category_id
    @open_bill_occurrences_by_category_id ||= RecurringOccurrence
      .open_bills_due(family, start_date..end_date)
      .group_by { |occurrence| occurrence.recurring_transaction.category_id }
  end

  def category_median_monthly_expense(category)
    income_statement.median_expense(category: category)
  end

  def category_avg_monthly_expense(category)
    income_statement.avg_expense(category: category)
  end

  # category_median_monthly_expense and category_avg_monthly_expense at each
  # value, as DS::ValuePair takes them.
  def category_median_monthly_expense_values(category)
    income_statement.at_each_value { |statement| Money.new(statement.median_expense(category: category), currency) }
  end

  def category_avg_monthly_expense_values(category)
    income_statement.at_each_value { |statement| Money.new(statement.avg_expense(category: category), currency) }
  end

  def available_to_spend
    (budgeted_spending || 0) - actual_spending
  end

  def percent_of_budget_spent
    return 0 unless budgeted_spending > 0

    (actual_spending / budgeted_spending.to_f) * 100
  end

  # The part of actual_spending that paid bills, line by line: a line's
  # refunds can bring its spending below its bills, and actual_spending only
  # counts what is left. Uncategorized spending is in actual_spending, so its
  # synthetic line is counted too.
  def bills_paid
    bill_line_keys.sum { |key| [ bills_paid_for(key), actual_spending_for(key) ].min }
  end

  # What the pace leaves out of the flexible budget, line by line over the
  # lines bills_paid counts (BudgetCategory#outside_pace_within_budget).
  def outside_pace_within_budget
    (budget_categories.reject(&:subcategory?) + [ uncategorized_budget_category ]).sum(&:outside_pace_within_budget)
  end

  # The part of budget_category_actual_spending the pace leaves out of spent:
  # bills paid and money toward a debt or a goal, each payment once. Gross of
  # refunds, as budget_category_bills_paid.
  def budget_category_paid_outside_pace(budget_category)
    paid_for(:outside_pace, category_key(budget_category))
  end

  # =============================================================================
  # Pace: spending outside bills, week by week (docs/specs/spending-pace.spec.html)
  # =============================================================================

  # The month's pace, or nil with no budgeted spending to pace against.
  def pace
    return nil unless budgeted_spending.to_d.positive?

    @pace ||= Budget::Pace.new(
      flexible_budget: budgeted_spending - outside_pace_within_budget,
      start_date: start_date,
      end_date: end_date,
      spent_through: ->(date) { pace_spent_through(date) }
    )
  end

  # Each budgeted line's own pace, for notifications and the verdict records.
  def category_paces
    budget_categories.filter_map { |bc| [ bc, bc.pace ] if bc.pace }.to_h
  end

  # Spending outside bills from the period's start through `date` for one line,
  # which a budget proposal reads.
  def spending_outside_bills_through(date, budget_category:)
    spending_outside_through(:bills, date, budget_category)
  end

  # The pace's spent from the period's start through `date` (#term-spent):
  # spending outside bills paid and money toward a debt or a goal.
  def pace_spent_through(date, budget_category: nil)
    spending_outside_through(:outside_pace, date, budget_category)
  end

  # How much the budgeted spending is past the expected income, or nil when
  # it is within it (#income-line).
  def budgeted_over_expected_income_money
    return nil if budgeted_spending.nil? || expected_income.nil?

    over = budgeted_spending - expected_income
    Money.new(over, currency) if over.positive?
  end

  # Keeps a record each time the month's verdict or a line's changes.
  def record_pace_verdicts!
    return unless pace

    PaceVerdict.record!(budget: self, pace: pace)
    category_paces.each { |bc, line_pace| PaceVerdict.record!(budget: self, pace: line_pace, category: bc.category) }
  end

  # The rule each line follows (BudgetCategory#near_limit?), for the whole budget.
  def near_limit?
    !available_to_spend.negative? && percent_of_budget_spent >= BudgetCategory::NEAR_LIMIT_PERCENT &&
      BudgetCategory.near_limit_outside_bills?(spent: actual_spending, bills_paid: bills_paid, available: available_to_spend)
  end

  def overage_percent
    return 0 unless available_to_spend.negative?

    available_to_spend.abs / actual_spending.to_f * 100
  end

  # =============================================================================
  # Budget allocations: How much user has budgeted for all parent categories combined
  # =============================================================================
  def allocated_spending
    budget_categories.reject { |bc| bc.subcategory? }.sum(&:budgeted_spending)
  end

  def allocated_percent
    return 0 unless budgeted_spending && budgeted_spending > 0

    (allocated_spending / budgeted_spending.to_f) * 100
  end

  def available_to_allocate
    (budgeted_spending || 0) - allocated_spending
  end

  # Informational aggregate only -- deliberately kept out of
  # `allocated_spending` and `available_to_allocate`, which stay a pure
  # "what did I plan to spend this month" pair. Ring-fenced subcategories
  # carry their own surplus and their parent's is net of theirs, so summing
  # every non-inheriting category counts each amount once.
  def total_rolled_over
    budget_categories.reject(&:inherits_parent_budget?).sum(&:rolled_over_amount)
  end

  def allocations_valid?
    initialized? && available_to_allocate >= 0 && allocated_spending > 0
  end

  # =============================================================================
  # Income: How much user earned relative to what they expected to earn
  # =============================================================================
  def estimated_income
    income_statement.median_income(interval: "month")
  end

  def actual_income
    income_statement.income_totals(period: self.period).total
  end

  def expected_income_money
    return nil if monetizable_currency.nil?

    Money.new(expected_income || 0, monetizable_currency)
  end

  def actual_income_percent
    return 0 unless expected_income && expected_income > 0

    (actual_income / expected_income.to_f) * 100
  end

  def remaining_expected_income
    (expected_income || 0) - actual_income
  end

  def surplus_percent
    return 0 unless remaining_expected_income.negative?
    return 100 unless expected_income && expected_income > 0

    remaining_expected_income.abs / expected_income.to_f * 100
  end

  private
    def valid_budget_date_range
      @valid_budget_date_range ||= self.class.valid_budget_date_range(family)
    end

    def family_cash_accounts
      family.accounts.visible.included_in_reports.where(accountable_type: "Depository")
    end

    # A personal budget's owner's accounts; on the household budget, the
    # viewer's, or every account with no viewer.
    def for_reader(accounts)
      if user_id.present?
        accounts.where(owner_id: user_id)
      elsif current_user
        accounts.accessible_by(current_user)
      else
        accounts
      end
    end

    # The reader cash_accounts reads for: a personal budget's owner, else the
    # viewer. nil with neither. Its declared income sets the payday.
    def paycheck_planner
      return @paycheck_planner if defined?(@paycheck_planner)

      reader = user || current_user
      @paycheck_planner = reader && RecurringTransaction::PaycheckPlanner.new(family, user: reader)
    end

    # Use the same known-subtotal policy as goal backing. A foreign balance
    # without a rate is unavailable, never newly "free" cash at a 1:1 rate.
    # Zero without a rate, its currency added to `unconverted`.
    def convert_to_budget_currency(amount, from_currency, unconverted:)
      return amount.to_d if from_currency == currency || amount.to_d.zero?

      rate = ExchangeRate.find_or_fetch_rate(from: from_currency, to: currency, date: Date.current, value: value)&.rate
      return amount.to_d * rate if rate && rate.to_d.positive?

      unconverted << from_currency
      0.to_d
    end
    def income_statement
      @income_statement ||= family.income_statement(user: current_user, accounts: income_statement_accounts, value: value)
    end

    # nil for the household budget (IncomeStatement falls back to whatever
    # `current_user` can see, unchanged pre-personal-budgets behavior). For a
    # personal budget, restrict to the owner's own accounts so a shared
    # viewer sees the owner's numbers, and household vs. personal actually
    # differ instead of both reflecting the viewer's full accessible set.
    def income_statement_accounts
      return @income_statement_accounts if @income_statement_accounts

      family.accounts.where(owner_id: user_id).included_in_reports if user_id.present?
    end

    def net_totals
      @net_totals ||= income_statement.net_category_totals(period: period)
    end

    # Category totals by budget line key, per period: the budget's own, or the
    # part of it through a day for the pace, from `statement`.
    def category_totals_by_key(kind, at, statement: income_statement)
      @category_totals_by_key ||= {}
      @category_totals_by_key[[ kind, at.start_date, at.end_date, statement.value ]] ||= begin
        totals = case kind
        when :expense then statement.expense_totals(period: at)
        when :income then statement.income_totals(period: at)
        when :bills then statement.bill_expense_totals(period: at)
        when :outside_pace then statement.bill_expense_totals(period: at, toward_debts_and_goals: true)
        end
        totals.category_totals.index_by { |ct| ct.category.id || stable_synthetic_key(ct.category) }
      end
    end

    def category_key(budget_category)
      budget_category.category_id || stable_synthetic_key(budget_category.category)
    end

    def actual_spending_for(key, at = period, statement: income_statement)
      expense = category_totals_by_key(:expense, at, statement: statement)[key]&.total || 0
      refund = category_totals_by_key(:income, at, statement: statement)[key]&.total || 0
      [ expense - refund, 0 ].max
    end

    def bills_paid_for(key, at = period)
      paid_for(:bills, key, at)
    end

    # `kind` :bills or :outside_pace, the bills paid or all the pace leaves out.
    def paid_for(kind, key, at = period)
      category_totals_by_key(kind, at)[key]&.total || 0
    end

    # Spending outside what `kind` of paid_for counts, through `date`, for the
    # whole budget or one line, by the rules actual_spending and bills_paid follow.
    def spending_outside_through(kind, date, budget_category)
      return 0 if date < start_date

      at = period_through(date)
      if budget_category
        key = category_key(budget_category)
        spent = actual_spending_for(key, at)
        spent - [ paid_for(kind, key, at), spent ].min
      else
        # Over every top-level category, budgeted or not: a payment no line
        # plans for, such as a goal's contribution in a category made after the
        # budget, stays out of spent too. A parent's total holds its children's.
        keys = category_totals_by_key(kind, at).filter_map { |key, total| key if total.category.parent_id.nil? }
        income_statement.net_category_totals(period: at).total_net_expense -
          keys.sum { |key| [ paid_for(kind, key, at), actual_spending_for(key, at) ].min }
      end
    end

    # The lines bills_paid counts: every parent line and uncategorized spending.
    def bill_line_keys
      (budget_categories.reject(&:subcategory?).map { |bc| category_key(bc) } + [ :uncategorized ]).uniq
    end

    def period_through(date)
      Period.custom(start_date: start_date, end_date: date.clamp(start_date, end_date))
    end

    def stable_synthetic_key(category)
      if category.uncategorized?
        :uncategorized
      elsif category.other_investments?
        :other_investments
      end
    end
end

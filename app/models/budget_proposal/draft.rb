# A month's budget drafted from how the owner spends (docs/specs/budget-rebuild.spec.html):
# each category's usual spending outside bills over its stable months, the month's bills in
# full, and the declared income landing in the month, cut to fit it (#stable, #fit). It only
# reads: the budget changes when the owner says yes and the assistant sets it (update_budget).
class BudgetProposal::Draft
  HISTORY_MONTHS = 12
  MIN_MONTHS = 3
  # A category's month is a one-off burst when it spent this many times its other months' median.
  BURST_FACTOR = 3
  MONTH_FORMAT = "%Y-%m"

  Line = Data.define(:category, :usual, :need, :proposed, :bills, :kept, :fixed) do
    def cut = usual && proposed < usual ? usual - proposed : 0
    def budget = proposed + bills
    def room = fixed || kept || need.nil? ? 0 : [ proposed - need, 0 ].max
  end
  SetAside = Data.define(:category, :start_date, :reason)
  Cut = Data.define(:category, :amount, :strategy)
  Month = Data.define(:start_date, :reader)

  attr_reader :family, :user, :start_date, :end_date

  # set_aside: [{ month: "YYYY-MM", category: name or blank for every category, reason: }];
  # count: [{ month:, category: }], months the owner said were normal;
  # cut_order: category names his Strategy cuts first; amounts: { name => amount } he chose.
  def initialize(family:, user:, start_date:, set_aside: [], count: [], cut_order: [], amounts: {})
    @family, @user = family, user
    @start_date, @end_date = Budget.period_for(start_date, family: family)
    @set_aside_asked = Array(set_aside).map { |entry| entry.to_h.symbolize_keys }
    @count_asked = Array(count).map { |entry| entry.to_h.symbolize_keys }
    @cut_order = Array(cut_order).map { |name| name.to_s.downcase }
    @amounts = amounts.to_h.transform_keys { |name| name.to_s.downcase }.transform_values(&:to_d)
  end

  # Three months of spending, the least a usual month can be read from.
  def eligible?
    months.count { |month| month.reader.actual_spending.positive? } >= MIN_MONTHS
  end

  def month_name = I18n.l(start_date, format: "%B")

  def lines
    fit
    @lines
  end

  def set_asides
    lines
    @set_asides.uniq { |set_aside| [ set_aside.category&.id, set_aside.start_date ] }
  end

  def cuts
    lines
    @cuts
  end

  # Each category's spending outside bills by month, and the months read as bursts, for the
  # assistant to judge which to set aside.
  def spending_history
    lines
    @history
  end

  # The pace records of the months read (#reads): each change in the month's pace verdict, or a
  # category's, with the week it came in. No amounts.
  def pace_records
    budgets = family.budgets.where(user: Budget.owner_for(family, user: user), start_date: months.map(&:start_date))
    PaceVerdict.where(budget: budgets).includes(:budget, :category).order(:created_at).group_by(&:budget)
      .sort_by { |budget, _records| budget.start_date }
      .map do |budget, records|
        { month: budget.start_date.strftime(MONTH_FORMAT),
          changes: records.map { |record| { category: record.category&.name, week_starting: record.week_start_date.iso8601, verdict: record.verdict, weeks_behind: record.weeks_behind }.compact } }
      end
  end

  # The records of notifications sent in the months read (#reads): what Sure warned about each
  # month, each line with how many times it was told. Only those delivered count.
  def notifications_sent
    return [] if months.empty?

    user.daily_notifications.where(sent_on: months.first.start_date..months.last.reader.end_date).where.not(delivered_at: nil).order(:sent_on)
      .group_by { |notification| Budget.period_for(notification.sent_on, family: family).first }
      .map { |month_start, notifications| { month: month_start.strftime(MONTH_FORMAT), told: notifications.map { |notification| notification.row.line(notification.item) }.tally } }
  end

  # How far the month falls short of its expected income with every category at its need.
  def short_by
    lines
    @short_by
  end

  # Bills of the month with no category, which the budget's total still covers.
  def uncategorized_bills = bills_by_category_id.fetch(nil, 0.to_d)

  def bills_total = lines.sum(&:bills) + uncategorized_bills

  def budgeted_spending = lines.sum(&:budget) + uncategorized_bills

  # The declared income landing in the month; nil when none is declared.
  def expected_income
    return @expected_income if defined?(@expected_income)

    occurrences = family.recurring_occurrences.where.not(status: :skipped)
      .joins(:recurring_transaction)
      .where(recurring_transactions: { status: :active, bill_type: :income, manual: true })
      .merge(RecurringTransaction.accessible_by(user))
      .where(due_on: start_date..end_date)
      .includes(:recurring_transaction)
      .to_a
    @expected_income = occurrences.any? ? occurrences.sum { |occurrence| in_family_currency(occurrence.resolved_expected_amount_money) } : nil
  end

  # What the month leaves for the first goal once it fits.
  def left
    income = expected_income
    income && !short_by ? [ income - budgeted_spending, 0 ].max : nil
  end

  def first_goal = Goal.active_prepared_for(family).find { |goal| goal.state == "active" }

  # update_budget's arguments, which a yes passes as they are.
  def update_budget_arguments
    {
      month: start_date.strftime(MONTH_FORMAT),
      budgeted_spending: budgeted_spending.to_f,
      expected_income: expected_income&.to_f,
      categories: lines.map { |line| { category: line.category.name, amount: line.budget.to_f } }
    }.compact
  end

  def arguments
    {
      month: start_date.strftime(MONTH_FORMAT),
      set_aside: @set_aside_asked, count: @count_asked, cut_order: @cut_order, amounts: @amounts.transform_values(&:to_f)
    }.select { |_key, value| value.present? }
  end

  def to_h
    {
      month: start_date.strftime(MONTH_FORMAT),
      period: { start_date: start_date, end_date: end_date },
      currency: family.currency,
      months_read: months.size,
      categories: lines.map do |line|
        { category: line.category.name, usually: line.usual&.to_f, proposed: line.proposed.to_f, bills: line.bills.to_f,
          cut: line.cut.to_f, kept_its_budget: line.kept, chosen_by_owner: line.fixed }
      end,
      bills_total: bills_total.to_f,
      budgeted_spending: budgeted_spending.to_f,
      expected_income: expected_income&.to_f,
      set_aside: set_asides.map do |set_aside|
        { month: set_aside.start_date.strftime(MONTH_FORMAT), category: set_aside.category&.name, reason: set_aside.reason }
      end,
      cuts: cuts.map { |cut| { category: cut.category.name, below_usual_by: cut.amount.to_f } },
      short_by: short_by&.to_f,
      left_for_first_goal: left && { amount: left.to_f, goal: first_goal&.name },
      update_budget: update_budget_arguments
    }
  end

  # The proposal as the assistant's message (mockups/budget-rebuild/01-proposal-chat).
  def markdown
    month = month_name
    parts = [ t("intro", month:, count: months.size, words: t("count_words").fetch(months.size)) ]

    rows = lines.map { |line| "| #{line.category.name} | #{line.usual ? money(line.usual) : "–"} | #{money(line.proposed)} |" }
    rows << "| #{t("bills")} | #{money(bills_total)} | #{money(bills_total)} |" if bills_total.positive?
    rows << "| **#{t("budgeted_spending")}** | | **#{money(budgeted_spending)}** |"
    rows << "| **#{t("expected_income")}** | | **#{money(expected_income)}** |" if expected_income
    parts << [ "| #{t("category")} | #{t("usually")} | #{month} |", "|---|---:|---:|", *rows ].join("\n")

    parts << t("set_aside", list: set_asides.map { |set_aside| set_aside_words(set_aside) }.to_sentence) if set_asides.any?
    kept = lines.select(&:kept)
    parts << t("kept", list: kept.map { |line| line.category.name }.to_sentence) if kept.any?
    parts << fit_words
    parts << t("ask_yes", month:)
    parts.compact.join("\n\n")
  end

  private
    def t(key, **) = I18n.t("budget_proposals.draft.#{key}", **)

    def money(amount) = Money.new(amount, family.currency).format(precision: 0)

    def set_aside_words(set_aside)
      month = I18n.l(set_aside.start_date, format: "%B")
      key = set_aside.category ? "set_aside_category" : "set_aside_month"
      t(key, month:, category: set_aside.category&.name, reason: set_aside.reason)
    end

    def fit_words
      words = []
      if cuts.any?
        list = cuts.map { |cut| t("cut_item", category: cut.category.name, amount: money(cut.amount)) }
        words << t(cuts.first.strategy ? "cuts_by_strategy" : "cuts", first: list.first, rest: list.drop(1).to_sentence, count: list.size)
      end
      if short_by
        words << t("short", month: month_name, amount: money(short_by))
      elsif left&.positive?
        goal = first_goal
        words << (goal ? t("left_for_goal", amount: money(left), goal: goal.name) : t("left", amount: money(left)))
      elsif expected_income.nil?
        words << t("no_income", month: month_name)
      end
      words.join(" ").presence
    end

    # Each budget period from the first with spending through the one before this, as the
    # owner's budget reads it.
    def months
      @months ||= (1..HISTORY_MONTHS).map { |back| month_for(start_date << back) }.reverse
        .drop_while { |month| !month.reader.actual_spending.positive? }
    end

    def month_for(date)
      month_start, month_end = Budget.period_for(date, family: family)
      Month.new(start_date: month_start, reader: reader_for(month_start, month_end))
    end

    # An unsaved budget of the owner's for the period, read only for its spending.
    def reader_for(period_start, period_end)
      Budget.new(family: family, user: Budget.owner_for(family, user: user), start_date: period_start, end_date: period_end,
        currency: family.currency).tap { |budget| budget.current_user = user }
    end

    def spent(month, category)
      reader = month.reader
      reader.spending_outside_bills_through(reader.end_date, budget_category: BudgetCategory.new(budget: reader, category: category))
    end

    def categories
      @categories ||= family.categories.roots.order(:name).to_a
    end

    # Fits the lines to the month's income (#fit): cuts in the Strategy's order, else the
    # categories furthest above their need, each no lower than its need, until they fit.
    def fit
      return if @lines

      @set_asides = []
      @history = []
      @cuts = []
      @short_by = nil
      lines = categories.filter_map { |category| line_for(category) }
      over = expected_income ? lines.sum(&:budget) + uncategorized_bills - expected_income : 0

      if over.positive?
        named = @cut_order.filter_map { |name| lines.find { |line| line.category.name.downcase == name } }
        order = named + (lines - named).sort_by { |line| -line.room }
        order.each do |line|
          break unless over.positive?
          cut = [ line.room, over.ceil ].min
          next unless cut.positive?

          index = lines.index(line)
          lines[index] = line.with(proposed: line.proposed - cut)
          @cuts << Cut.new(category: line.category, amount: lines[index].cut, strategy: named.include?(line))
          over -= cut
        end
        @short_by = over if over.positive?
      end
      @lines = lines
    end

    def line_for(category)
      series = months.map { |month| [ month, spent(month, category).to_d ] }.drop_while { |_month, amount| amount.zero? }
      aside = series.filter_map { |month, amount| set_aside_for(category, month, amount, series) }
      @set_asides.concat(aside)
      if series.any?
        @history << { category: category.name, months: series.to_h { |month, amount| [ month.start_date.strftime(MONTH_FORMAT), amount.round.to_i ] },
                      bursts: aside.map { |set_aside| set_aside.start_date.strftime(MONTH_FORMAT) } }
      end
      stable = series.reject { |month, _amount| aside.any? { |set_aside| set_aside.start_date == month.start_date } }.map(&:last)
      bills = bills_by_category_id.fetch(category.id, 0.to_d)
      usual = stable.any? ? (stable.sum / stable.size).round : nil
      need = stable.min&.round
      chosen = @amounts[category.name.downcase]

      if chosen
        Line.new(category:, usual:, need:, proposed: chosen, bills:, kept: false, fixed: true)
      elsif usual
        Line.new(category:, usual:, need:, proposed: usual, bills:, kept: false, fixed: false) if usual.positive? || bills.positive?
      else
        budget = [ current_budget_for(category), bills ].max
        Line.new(category:, usual: nil, need: nil, proposed: budget - bills, bills:, kept: true, fixed: false) if budget.positive?
      end
    end

    def set_aside_for(category, month, amount, series)
      return if counted?(category, month)

      asked = @set_aside_asked.find { |entry| entry_month?(entry, month) && entry_for?(entry, category) }
      return SetAside.new(category: entry_category(asked), start_date: month.start_date, reason: asked[:reason].to_s.squish.presence || t("burst")) if asked
      return unless burst?(amount, series.reject { |other, _| other == month }.map(&:last))

      SetAside.new(category:, start_date: month.start_date, reason: t("burst"))
    end

    def burst?(amount, others)
      return false if others.empty?

      sorted = others.sort
      median = (sorted[(sorted.size - 1) / 2] + sorted[sorted.size / 2]) / 2
      median.positive? && amount > median * BURST_FACTOR
    end

    def counted?(category, month)
      @count_asked.any? { |entry| entry_month?(entry, month) && entry_for?(entry, category) }
    end

    def entry_month?(entry, month) = entry[:month].to_s == month.start_date.strftime(MONTH_FORMAT)

    def entry_for?(entry, category) = entry[:category].blank? || entry[:category].to_s.casecmp?(category.name)

    def entry_category(entry) = entry[:category].present? ? categories.find { |category| category.name.casecmp?(entry[:category].to_s) } : nil

    def current_budget_for(category)
      @current_budget = Budget.find_existing(family, start_date:, user:) unless defined?(@current_budget)
      @current_budget&.budget_categories&.find { |line| line.category_id == category.id }&.budgeted_spending.to_d
    end

    # Every bill of the month in full, by root category id: what is still due, and in a
    # running month what was already paid.
    def bills_by_category_id
      @bills_by_category_id ||= begin
        totals = Hash.new(0.to_d)
        RecurringOccurrence.open_bills_due(family, start_date..end_date, series: RecurringTransaction.accessible_by(user)).each do |occurrence|
          category = occurrence.recurring_transaction.category
          totals[category && (category.parent_id || category.id)] += in_family_currency(occurrence.remaining_spending_money)
        end
        if start_date <= Date.current
          reader = reader_for(start_date, end_date)
          categories.each { |category| totals[category.id] += reader.budget_category_bills_paid(BudgetCategory.new(budget: reader, category:)) }
        end
        totals
      end
    end

    def in_family_currency(money)
      money.exchange_to(family.currency).amount
    rescue Money::ConversionError
      0.to_d
    end
end

# Once the first income of a month comes in after a month that left a surplus
# (docs/specs/spending-pace.spec.html#term-surplus): there is extra to put
# toward the first goal in Goals' order. Told once a month. It opens a new
# transfer to the account that goal is paid into, filled with the surplus;
# with no such account the user can open, the goal itself.
class DailyNotification::ExtraMoney < DailyNotification::Row
  def self.advice? = true

  def self.describe(item)
    I18n.t("daily_notifications.extra_money", goal: item["goal_name"])
  end

  def self.facts(item)
    { "goal" => item["goal_name"] }
  end

  def items
    this_start, = Budget.period_for(today, family: family)
    return [] if sent.exists?(sent_on: this_start..)

    surplus = last_surplus(this_start)
    return [] unless surplus&.positive? && income_since?(this_start)

    goal = first_goal
    return [] unless goal

    account = paid_into(goal)
    path = account ? new_transfer_path(to_account_id: account.id, amount: surplus.to_s("F")) : goal_path(goal)
    [ { "kind" => self.class.kind, "goal_id" => goal.id, "goal_name" => goal.name, "account_id" => account&.id,
      "amount" => surplus.to_s, "currency" => @last_budget.currency, "path" => path } ]
  end

  private
    def last_surplus(this_start)
      @last_budget = Budget.find_existing(family, start_date: this_start - 1, user: user)
      return unless @last_budget&.initialized?

      @last_budget.pace&.surplus&.to_d&.round(Money::Currency.new(@last_budget.currency).default_precision)
    end

    def income_since?(start)
      period = Period.custom(start_date: start, end_date: today)
      family.income_statement(user: user).income_totals(period: period).total.to_d.positive?
    end

    def first_goal
      Goal.active_prepared_for(family).find { |goal| goal.state == "active" }
    end

    def paid_into(goal)
      account_ids = goal.goal_accounts.order(:created_at).pluck(:account_id)
      accounts = family.accounts.accessible_by(user).active.where(id: account_ids).index_by(&:id)
      account_ids.lazy.filter_map { |id| accounts[id] }.first
    end
end

# frozen_string_literal: true

# Lists the family's goals as the Goals page shows them: the active goals in
# the family's order (Goal::Order), then the rest, with each debt goal's
# payoff from Goal::PayoffPlan (goals spec #assistant-goals).
class Assistant::Function::GetGoals < Assistant::Function
  self.changes_data = false

  NO_PAYOFF = "none: no planned bill pays this to zero within 5 years"

  class << self
    def name
      "get_goals"
    end

    def description
      <<~INSTRUCTIONS
        List the user's goals, savings and debt. Active goals come first in
        the family's order (place 1 is the top goal, finished first); which
        debt comes first is this order. debt_strategy says how debt goals are
        placed among themselves: highest_rate (by the debt's rate) or my_order
        (where the user moved them). A debt goal pays one loan or card to zero
        by its target month: owed, paid down since it was set, and the month
        the bills paying it reach zero (paid_off_in). debt_free_in is the
        month the last debt goal in the order is paid off.
      INSTRUCTIONS
    end
  end

  def progress_label(_params = {})
    progress_t
  end

  def call(_params = {})
    order = Goal::Order.new(family)
    plan = Goal::PayoffPlan.new(family)
    places = order.goals.each_with_index.to_h { |goal, index| [ goal.id, index + 1 ] }
    goals = Goal.prepared_for(family, scope: family.goals.includes(debt_account: :accountable))
                .sort_by { |goal| [ places.fetch(goal.id, places.size + 1), goal.name.downcase ] }

    {
      debt_strategy: order.debt_strategy,
      debt_free_in: (month(plan.debt_free_in) || NO_PAYOFF if order.debt_goals.any?),
      goals: goals.map do |goal|
        goal.payoff_plan = plan if goal.debt?
        { id: goal.id, place: places[goal.id], name: goal.name, goal_type: goal.goal_type, state: goal.state }
          .merge(goal.debt? ? debt_fields(goal) : savings_fields(goal))
          .compact
      end
    }.compact
  end

  private
    def debt_fields(goal)
      {
        debt_account_name: goal.debt_account.name,
        currency: goal.currency,
        status: goal.status.to_s,
        target_month: month(goal.target_month),
        owed_formatted: goal.debt_owed_money.format,
        started_at_formatted: goal.debt_started_money.format,
        paid_down_formatted: goal.debt_paid_down_money.format,
        progress_percent: (goal.debt_progress * 100).round,
        paid_off_in: goal.completed? ? nil : (month(goal.paid_off_in) || NO_PAYOFF),
        months_ahead_of_target: (goal.months_ahead_of_target unless goal.completed?),
        paid_off_on: goal.paid_off_on&.iso8601
      }
    end

    def savings_fields(goal)
      {
        kind: goal.kind,
        currency: goal.currency,
        target_amount: goal.target_amount.to_s,
        target_amount_formatted: goal.target_amount_money.format,
        target_date: goal.target_date&.iso8601,
        progress_amount_formatted: goal.progress_amount_money.format,
        progress_percent: goal.progress_percent,
        remaining_amount_formatted: goal.remaining_amount_money.format,
        linked_account_names: goal.linked_accounts.map(&:name),
        notes: goal.notes
      }
    end

    def month(date)
      date&.strftime("%Y-%m")
    end
end

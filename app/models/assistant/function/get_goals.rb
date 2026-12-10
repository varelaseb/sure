# frozen_string_literal: true

# Lists the family's goals as the Goals page shows them.
class Assistant::Function::GetGoals < Assistant::Function
  self.changes_data = false

  class << self
    def name
      "get_goals"
    end

    def description
      <<~INSTRUCTIONS
        List the user's savings goals: target, date, progress, state and the
        accounts that fund each. Goals hold savings targets only; a debt's
        payoff lives in its bills.
      INSTRUCTIONS
    end
  end

  def call(_params = {})
    {
      goals: Goal.prepared_for(family).map do |goal|
        {
          id: goal.id,
          name: goal.name,
          state: goal.state,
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
        }.compact
      end
    }
  end
end

# An extra amount a month the owner tries on a debt goal's page (goals spec
# #goals-extra): the range it can be picked from and what it does to the
# payoff. Trying it saves nothing and changes no bill.
class Goal::PayoffTrial
  # The range runs to about a third of what the debt owes, so its far end
  # clears the debt within a few months; it moves in fiftieths of that.
  RANGE_SHARE_OF_OWED = 3
  STEPS = 50

  attr_reader :goal

  def initialize(goal, amount = nil)
    @goal = goal
    @requested = amount
  end

  def max
    @max ||= begin
      third = goal.debt_owed_money.amount / RANGE_SHARE_OF_OWED
      third.positive? ? one_significant_figure(third) : 0
    end
  end

  def step
    max.positive? ? [ max / STEPS, 1 ].max : 1
  end

  def amount
    @amount ||= begin
      value = BigDecimal(@requested.to_s, exception: false) || 0
      value = (value / step).round * step
      value.clamp(0, max)
    end
  end

  def amount_money
    Money.new(amount, goal.currency)
  end

  def max_money
    Money.new(max, goal.currency)
  end

  def tried?
    amount.positive?
  end

  def what_if
    @what_if ||= goal.payoff_with_extra(amount)
  end

  def interest_total_money
    goal.payoff_projection.interest_total
  end

  private
    def one_significant_figure(value)
      magnitude = BigDecimal(10)**Math.log10(value).floor
      (value / magnitude).floor * magnitude
    end
end

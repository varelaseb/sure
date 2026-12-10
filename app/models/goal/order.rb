# The family's one order of active goals, savings and debt together (goals
# spec #goal-order). `goals.position` holds the owner's order; on the highest
# rate first debt strategy (#debt-strategy) the debt goals are placed among
# themselves by their debt's month's rate in the places debt goals hold, so a
# rate change reorders them at once.
class Goal::Order
  DEBT_STRATEGIES = %w[highest_rate my_order].freeze

  attr_reader :family

  def initialize(family)
    @family = family
  end

  # Active goals in order, the top goal first.
  def goals
    @goals ||= begin
      list = family.goals.where(state: "active")
                   .includes(debt_account: :accountable)
                   .order(Arel.sql("position ASC NULLS LAST"), :created_at, :id)
                   .to_a
      highest_rate? ? place_debts_by_rate(list) : list
    end
  end

  def top_goal
    goals.first
  end

  def debt_goals
    goals.select(&:debt?)
  end

  def debt_strategy
    family.debt_strategy
  end

  def highest_rate?
    debt_strategy == "highest_rate"
  end

  # Switching to My order keeps the order shown, so it stays put until the
  # owner moves a goal.
  def debt_strategy=(strategy)
    raise ArgumentError, "unknown debt strategy #{strategy}" unless DEBT_STRATEGIES.include?(strategy)

    Goal.transaction do
      persist!(goals) if strategy == "my_order"
      family.update!(debt_strategy: strategy)
    end
    reset!
  end

  def move_up(goal)
    move(goal, -1)
  end

  def move_down(goal)
    move(goal, 1)
  end

  # Whether moving the goal one place (-1 up, 1 down) changes the order.
  def movable?(goal, step)
    !swap_index(goal, step).nil?
  end

  # The month's rate of a debt goal's debt, as a fraction; nil without one.
  def self.monthly_rate_for(goal)
    debt = goal.debt_account&.accountable
    return unless debt.respond_to?(:monthly_rate)

    debt.monthly_rate(debt.yearly_rate_on(Date.current))
  end

  private
    # Swaps the goal with its neighbour. On highest rate first a debt goal
    # passes only savings goals: its place among debt goals follows its rate.
    # Returns whether the order changed.
    def move(goal, step)
      index = goals.index { |listed| listed.id == goal.id }
      other = swap_index(goal, step)
      return false if other.nil?

      list = goals.dup
      list[index], list[other] = list[other], list[index]
      Goal.transaction { persist!(list) }
      reset!
      true
    end

    # The place the goal would swap into, or nil when the move changes nothing.
    def swap_index(goal, step)
      index = goals.index { |listed| listed.id == goal.id }
      return if index.nil?

      other = index + step
      return unless other.between?(0, goals.size - 1)
      return if highest_rate? && goals[index].debt? && goals[other].debt?

      other
    end

    # A save, so the assistant's change log (Assistant::ChangeLog) sees a move.
    def persist!(list)
      list.each_with_index do |listed, index|
        listed.update_attribute(:position, index + 1) unless listed.position == index + 1
      end
    end

    def place_debts_by_rate(list)
      slots = list.each_index.select { |index| list[index].debt? }
      ranked = slots.map { |index| list[index] }.each_with_index.sort_by do |goal, held|
        rate = self.class.monthly_rate_for(goal)
        [ rate.nil? ? 1 : 0, -(rate || 0), held ]
      end.map(&:first)

      placed = list.dup
      slots.zip(ranked).each { |index, goal| placed[index] = goal }
      placed
    end

    def reset!
      @goals = nil
    end
end

# frozen_string_literal: true

# Moves a goal in the family's order and sets the debt strategy, as Goals'
# up and down moves and its strategy picker do (Goal::Order; goals spec
# #goal-order, #debt-strategy, #strategy-where).
class Assistant::Function::UpdateGoalOrder < Assistant::Function
  self.changes_data = true

  class << self
    def name
      "update_goal_order"
    end

    def description
      <<~INSTRUCTIONS
        Change the family's goals' order, which says which goal is finished
        first and so which debt comes first. Set debt_strategy (highest_rate:
        debt goals placed by rate; my_order: where the user moves them), move
        goal_id to place (1 is the top goal), or both; the strategy is set
        first. On highest_rate a debt goal moves only past savings goals.
      INSTRUCTIONS
    end
  end

  def strict_mode?
    false
  end

  def params_schema
    build_schema(
      properties: {
        debt_strategy: { type: "string", enum: Goal::Order::DEBT_STRATEGIES },
        goal_id: { type: "string", description: "An active goal's ID from get_goals." },
        place: { type: "integer", description: "The goal's place in the order after the move, 1 for first." }
      }
    )
  end

  def progress_label(params = {})
    name = lookup_goal_name(progress_param(params, "goal_id"))
    name ? progress_t(:progress_named, name:) : progress_t
  end

  def call(params = {})
    strategy = params["debt_strategy"].presence
    return error("invalid_debt_strategy", "debt_strategy must be one of: #{Goal::Order::DEBT_STRATEGIES.join(', ')}.") if strategy && !Goal::Order::DEBT_STRATEGIES.include?(strategy)

    goal = nil
    if params.key?("goal_id")
      goal = valid_uuid?(params["goal_id"]) && family.goals.find_by(id: params["goal_id"], state: "active")
      return error("not_found", "No active goal with id '#{params["goal_id"]}'. Call get_goals for ids.") unless goal
      return error("invalid_place", "place must be a whole number from 1.") unless params["place"].to_s.match?(/\A\d+\z/) && params["place"].to_i.positive?
    end
    return error("nothing_to_change", "Pass debt_strategy, or goal_id with place.") if strategy.nil? && goal.nil?

    order = Goal::Order.new(family)
    before = names(order)
    failure = nil

    Goal.transaction do
      order.debt_strategy = strategy if strategy
      failure = move(order, goal, params["place"].to_i) if goal
      raise ActiveRecord::Rollback if failure
    end
    return failure if failure

    order = Goal::Order.new(family.reload)
    { success: true, debt_strategy: order.debt_strategy, order_before: before, order_after: names(order) }
  end

  private
    # One step at a time, as Goals moves a goal, so every rule of a move holds.
    def move(order, goal, place)
      target = place.clamp(1, order.goals.size) - 1
      while (index = order.goals.index(goal)) != target
        moved = index > target ? order.move_up(goal) : order.move_down(goal)
        next if moved

        return error(
          "blocked_by_strategy",
          "On highest_rate, debt goals are placed by rate and #{goal.name} cannot pass #{order.goals[index > target ? index - 1 : index + 1].name}. " \
          "Moving it needs debt_strategy my_order; ask the user whether to switch."
        )
      end
      nil
    end

    def names(order)
      order.goals.map(&:name)
    end

    def error(key, message)
      { success: false, error: key, message: message }
    end
end

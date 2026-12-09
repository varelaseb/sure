# frozen_string_literal: true

# Changes a goal's name, target, date or notes, and moves it between states,
# as the goal's edit form and its Pause, Resume, Complete, Archive, Unarchive
# and Reopen actions do (GoalsController#update and #perform_transition!).
class Assistant::Function::UpdateGoal < Assistant::Function
  EVENTS = %w[pause resume complete archive unarchive reopen].freeze

  class << self
    def name
      "update_goal"
    end

    def description
      <<~INSTRUCTIONS
        Change a savings goal: its name, target amount, target date or notes,
        or its state with event (pause, resume, complete, archive, unarchive,
        reopen). Pass only what changes. Its funding accounts are changed on
        the goal's page.
      INSTRUCTIONS
    end
  end

  def strict_mode?
    false
  end

  def params_schema
    build_schema(
      required: %w[goal_id],
      properties: {
        goal_id: { type: "string", description: "Goal ID from get_goals." },
        name: { type: "string" },
        target_amount: { type: "number", description: "In the goal's currency." },
        target_date: { type: "string", description: "YYYY-MM-DD, or an empty string to clear it." },
        notes: { type: "string" },
        event: { type: "string", enum: EVENTS }
      }
    )
  end

  def call(params = {})
    goal = valid_uuid?(params["goal_id"]) && family.goals.find_by(id: params["goal_id"])
    return error("not_found", "No goal with id '#{params["goal_id"]}'. Call get_goals for ids.") unless goal

    attributes = {}
    attributes[:name] = params["name"].to_s.strip if params.key?("name")
    attributes[:notes] = params["notes"].to_s.presence if params.key?("notes")

    if params.key?("target_amount")
      amount = BigDecimal(params["target_amount"].to_s, exception: false)
      return error("invalid_target_amount", "target_amount must be a number above zero.") unless amount&.finite? && amount.positive?
      attributes[:target_amount] = amount
    end

    if params.key?("target_date")
      if params["target_date"].blank?
        attributes[:target_date] = nil
      else
        date = begin
          Date.iso8601(params["target_date"].to_s)
        rescue Date::Error
          nil
        end
        return error("invalid_target_date", "target_date must be YYYY-MM-DD.") unless date
        attributes[:target_date] = date
      end
    end

    event = params["event"].presence
    return error("invalid_event", "event must be one of: #{EVENTS.join(', ')}.") if event && !EVENTS.include?(event)
    return error("nothing_to_change", "Pass a field to change or an event.") if attributes.empty? && event.nil?

    before = summary(goal)
    failure = nil

    Goal.transaction do
      if attributes.any?
        goal.assign_attributes(attributes)
        unless goal.save
          failure = goal.errors.full_messages.to_sentence
          raise ActiveRecord::Rollback
        end
      end

      if event
        unless goal.aasm.may_fire_event?(event.to_sym)
          failure = "A #{goal.state} goal cannot #{event}."
          raise ActiveRecord::Rollback
        end
        unless goal.public_send("#{event}!")
          failure = goal.errors.full_messages.to_sentence.presence || "The goal could not #{event}."
          raise ActiveRecord::Rollback
        end
      end
    end

    return error("update_failed", failure) if failure

    { success: true, before: before, after: summary(goal.reload) }
  end

  private
    def summary(goal)
      {
        id: goal.id,
        name: goal.name,
        state: goal.state,
        target_amount_formatted: goal.target_amount_money.format,
        target_date: goal.target_date&.iso8601,
        notes: goal.notes
      }
    end

    def error(key, message)
      { success: false, error: key, message: message }
    end
end

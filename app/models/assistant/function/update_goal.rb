# frozen_string_literal: true

# Changes a goal's name, target, date or notes, and moves it between states,
# as the goal's edit form and its Pause, Resume, Complete, Archive, Unarchive
# and Reopen actions do (GoalsController#update and #perform_transition!).
class Assistant::Function::UpdateGoal < Assistant::Function
  self.changes_data = true

  EVENTS = %w[pause resume complete archive unarchive reopen].freeze

  class << self
    def name
      "update_goal"
    end

    def description
      <<~INSTRUCTIONS
        Change a goal: its name, target amount, target date or notes, its
        funding accounts, or its state with event (pause, resume, complete,
        archive, unarchive, reopen). Pass only what changes. A debt goal's
        target_date is its target month, YYYY-MM; it has no target amount or
        funding accounts. Its place in the order is update_goal_order's.

        linked_account_names is the whole new set of funding accounts, by exact
        name from get_accounts (depository, investment or crypto). earmarks
        sets how much to reserve from a named account, in its own currency;
        null reserves its whole balance. Accounts left out of earmarks keep
        their reservation.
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
        target_date: { type: "string", description: "YYYY-MM-DD, YYYY-MM for a debt goal's month, or an empty string to clear it." },
        notes: { type: "string" },
        linked_account_names: { type: "array", items: { type: "string" }, description: "All funding accounts after the change. At least one." },
        earmarks: {
          type: "object",
          description: "Account name to amount reserved from it, or null for its whole balance, e.g. {\"Savings\": 2000}.",
          additionalProperties: { type: [ "number", "null" ] }
        },
        event: { type: "string", enum: EVENTS }
      }
    )
  end

  def progress_label(params = {})
    name = lookup_goal_name(progress_param(params, "goal_id")) || progress_text(progress_param(params, "name"))
    name ? progress_t(:progress_named, name:) : progress_t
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
        raw = params["target_date"].to_s
        raw = "#{raw}-01" if goal.debt? && raw.match?(/\A\d{4}-\d{2}\z/)
        date = begin
          Date.iso8601(raw)
        rescue Date::Error
          nil
        end
        return error("invalid_target_date", "target_date must be YYYY-MM-DD#{" or YYYY-MM" if goal.debt?}.") unless date
        attributes[:target_date] = date
      end
    end

    accounts = nil
    allocations = {}
    if params.key?("linked_account_names") || params.key?("earmarks")
      accounts, allocations, failure = resolve_funding(goal, params)
      return failure if failure
    end

    event = params["event"].presence
    return error("invalid_event", "event must be one of: #{EVENTS.join(', ')}.") if event && !EVENTS.include?(event)
    return error("nothing_to_change", "Pass a field to change or an event.") if attributes.empty? && accounts.nil? && event.nil?

    before = summary(goal)
    failure = nil

    Goal.transaction do
      if attributes.any? || accounts
        goal.assign_attributes(attributes)
        if accounts
          goal.sync_linked_accounts!(accounts, user: user, allocations: allocations)
        elsif !goal.save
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
  rescue ActiveRecord::RecordInvalid => e
    error("update_failed", e.record.errors.full_messages.to_sentence)
  end

  private
    # The accounts the goal's edit form offers (GoalsController#lookup_accounts),
    # matched by exact name. Without linked_account_names the current links
    # stay and only the earmarks named change.
    def resolve_funding(goal, params)
      fundable = user.accessible_accounts.where(accountable_type: Goal::FUNDABLE_ACCOUNT_TYPES).visible
      names = if params.key?("linked_account_names")
        Array(params["linked_account_names"]).map { |name| name.to_s.strip }.reject(&:blank?).uniq
      else
        fundable.where(id: goal.goal_accounts.select(:account_id)).pluck(:name).uniq
      end
      return [ nil, nil, error("no_linked_accounts", "A goal needs at least one funding account.") ] if names.empty?

      earmarks = params["earmarks"].is_a?(Hash) ? params["earmarks"] : {}
      unknown = earmarks.keys.map(&:to_s) - names
      return [ nil, nil, error("earmark_not_linked", "earmarks names accounts not linked: #{unknown.to_sentence}.") ] if unknown.any?

      grouped = fundable.where(name: names).group_by(&:name)
      missing = names - grouped.keys
      return [ nil, nil, error("unknown_accounts", "No fundable account named #{missing.to_sentence}. Use exact names from get_accounts.") ] if missing.any?

      ambiguous = grouped.select { |_, accounts| accounts.size > 1 }.keys
      return [ nil, nil, error("ambiguous_accounts", "More than one account is named #{ambiguous.to_sentence}. Ask the user which one.") ] if ambiguous.any?

      accounts = names.map { |name| grouped[name].first }
      allocations = {}
      earmarks.each do |name, amount|
        account = grouped[name.to_s].first
        if amount.nil?
          allocations[account.id.to_s] = nil
        else
          value = BigDecimal(amount.to_s, exception: false)
          return [ nil, nil, error("invalid_earmark", "The earmark for #{name} must be a positive number or null.") ] unless value&.finite? && value.positive?
          allocations[account.id.to_s] = value
        end
      end

      [ accounts, allocations, nil ]
    end

    def summary(goal)
      {
        id: goal.id,
        name: goal.name,
        state: goal.state,
        target_amount_formatted: goal.target_amount_money.format,
        target_date: goal.target_date&.iso8601,
        notes: goal.notes,
        funding: goal.goal_accounts.includes(:account).map do |link|
          { account: link.account.name, earmark: link.allocated_amount&.to_s || "whole balance" }
        end
      }
    end

    def error(key, message)
      { success: false, error: key, message: message }
    end
end

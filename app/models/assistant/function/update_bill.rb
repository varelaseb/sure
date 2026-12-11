class Assistant::Function::UpdateBill < Assistant::Function
  self.changes_data = true

  include Assistant::Function::BillsSupport

  # UI-parity only: exactly the fields the edit dialog exposes, its end
  # conditions (an installment's payment count, a subscription's cancelled
  # date) and every cadence its picker offers included, plus the account a
  # bill pays into, which makes it a transfer. No income flips (they change
  # sign), no currency.
  EDITABLE_BILL_TYPES = %w[bill subscription installment other].freeze
  FREQUENCIES = RecurringTransaction::FrequencyPreset::PRESETS + [ RecurringTransaction::FrequencyPreset::INTERVAL ]

  class << self
    def name
      "update_bill"
    end

    def description
      <<~INSTRUCTIONS
        Update one bill's configuration. Only pass the fields being changed.

        Rules:
        - amount is a positive magnitude; the bill keeps its own direction. An amount
          change applies from today forward -- occurrences already due keep the old
          figure, so a rent raise never restates last month's unpaid rent.
        - account_name / category_name must exactly match names from get_accounts /
          get_categories. Pass category_name "Uncategorized" to clear the category.
        - destination_account_name sets the account the bill pays into, such as a loan
          or card, making it a transfer from its account: each payment lowers that
          balance. A planned debt payment is such a bill on the debt's account.
        - Changing the schedule (frequency / due day) pins it: automatic detection
          will respect it as the user's intent from then on. A one-off (frequency
          once) moves to another date with due_on. To move one payment of a
          repeating bill, use update_bill_payment.
        - status "paused" sets the bill aside (no new occurrences); "active" resumes it.
        - frequency interval repeats every `interval` weeks, months or years
          (interval_unit weekly / monthly / yearly).
        - installment_count ends an installment plan after that many payments.
        - bill_type can move between bill, subscription, installment and other only.

        Confirm the change with the user before calling this.
      INSTRUCTIONS
    end
  end

  def strict_mode?
    false
  end

  def params_schema
    build_schema(
      required: %w[bill_id],
      properties: {
        bill_id: { type: "string", description: "The bill's id, exactly as returned by get_bills." },
        name: { type: "string" },
        amount: { type: "number", minimum: 0.01, description: "New positive magnitude; applies forward only." },
        account_name: { type: "string", description: "Exact account name from get_accounts." },
        destination_account_name: { type: "string", description: "Exact name of the account this bill pays into, from get_accounts. The bill needs an account it is paid from." },
        category_name: { type: "string", description: "Exact category name, or \"Uncategorized\" to clear." },
        bill_type: { type: "string", enum: EDITABLE_BILL_TYPES },
        status: { type: "string", enum: %w[active paused] },
        frequency: {
          type: "string",
          enum: FREQUENCIES,
          description: "New cadence. once is a single occurrence on due_on, else on the bill's next due date. Combine other cadences with due_day_of_month / second_due_day_of_month / weekday / month_of_year as needed."
        },
        interval: { type: "integer", minimum: 1, maximum: RecurringTransaction::FrequencyPreset::MAX_INTERVAL, description: "frequency interval only: repeat every N units." },
        interval_unit: { type: "string", enum: RecurringTransaction::FrequencyPreset::INTERVAL_UNITS, description: "frequency interval only." },
        installment_count: { type: "integer", minimum: 2, description: "installment only: total number of payments." },
        cancelled_on: { type: "string", description: "subscription only: date it was cancelled, YYYY-MM-DD, for reference; pause it to stop payments. Empty string clears it." },
        due_day_of_month: { type: "integer", minimum: 1, maximum: 31 },
        second_due_day_of_month: { type: "integer", minimum: 1, maximum: 31, description: "semimonthly only: the second day." },
        due_on: { type: "string", description: "once only: the payment's date, YYYY-MM-DD." },
        weekday: { type: "integer", minimum: 0, maximum: 6, description: "0 = Sunday." },
        month_of_year: { type: "integer", minimum: 1, maximum: 12 },
        autopay: { type: "boolean" },
        payment_url: { type: "string" },
        notes: { type: "string" },
        bank_reference: { type: "string", description: "#{BANK_REFERENCE_DESCRIPTION} Empty string clears it." },
        reference_only: { type: "boolean", description: REFERENCE_ONLY_DESCRIPTION },
        renews_on: { type: "string", description: "YYYY-MM-DD" },
        trial_ends_on: { type: "string", description: "YYYY-MM-DD" }
      }
    )
  end

  def progress_label(params = {})
    name = lookup_bill_name(progress_param(params, "bill_id")) || progress_text(progress_param(params, "name"))
    name ? progress_t(:progress_named, name:) : progress_t
  end

  def call(params = {})
    return recurring_disabled_result if recurring_disabled?

    series, error = find_writable_series(params["bill_id"])
    return error if error

    changed = []

    # Each step returns an error hash or nil; the first error aborts the call
    # before anything is saved.
    %i[apply_simple_fields apply_bill_type apply_amount apply_account apply_destination_account
       apply_category apply_status apply_schedule apply_installment_count].each do |step|
      if (error = send(step, series, params, changed))
        return error
      end
    end

    if changed.empty?
      return { error: "No recognized fields to change", hint: "Pass at least one editable field." }
    end

    unless series.save
      return { error: series.errors.full_messages.to_sentence, hint: "Fix the named fields and retry once." }
    end

    { updated: true, changed_fields: changed, bill: serialize_series(series.reload) }
  end

  private
    def apply_simple_fields(series, params, changed)
      { "name" => :name, "autopay" => :autopay, "payment_url" => :payment_url,
        "notes" => :notes, "bank_reference" => :bank_reference, "reference_only" => :reference_only, "renews_on" => :renews_on, "trial_ends_on" => :trial_ends_on,
        "cancelled_on" => :cancelled_on }.each do |key, attribute|
        next unless params.key?(key)

        value = params[key]

        # AR silently casts an unparseable date string to nil, which would
        # read back as "cleared" instead of "rejected". A blank still clears.
        if %w[renews_on trial_ends_on cancelled_on].include?(key) && value.present?
          begin
            value = Date.parse(value.to_s)
          rescue Date::Error
            return { error: "#{key} is not a valid date", hint: "Use YYYY-MM-DD." }
          end
        end

        series.public_send("#{attribute}=", value)
        changed << key
      end
      nil
    end

    def apply_bill_type(series, params, changed)
      return nil unless params.key?("bill_type")

      unless EDITABLE_BILL_TYPES.include?(series.bill_type)
        return {
          error: "#{series.display_name} is #{series.bill_type} and cannot change kind here",
          hint: "Only bill, subscription and installment kinds are editable."
        }
      end

      unless params["bill_type"].presence_in(EDITABLE_BILL_TYPES)
        return {
          error: "#{params["bill_type"].inspect} is not a kind this tool can set",
          hint: "Use one of: #{EDITABLE_BILL_TYPES.join(', ')}."
        }
      end

      series.bill_type = params["bill_type"]
      changed << "bill_type"
      nil
    end

    # Magnitude in, sign preserved: income is stored negative, so a raw
    # assignment would flip a paycheck into a bill. Forward-only pinning of
    # already-due occurrences is the model's own callback.
    def apply_amount(series, params, changed)
      return nil unless params.key?("amount")

      # BigDecimal parses "Infinity" and "NaN" as non-finite numbers; the tool
      # caller does not enforce params_schema, so both are rejected here the
      # same as unparseable input.
      magnitude = begin
        BigDecimal(params["amount"].to_s).abs
      rescue ArgumentError
        nil
      end
      if magnitude.nil? || !magnitude.finite?
        return { error: "amount is not a number", hint: "Pass a positive numeric magnitude." }
      end
      if magnitude.zero?
        return { error: "amount must be greater than zero", hint: "Pass a positive magnitude." }
      end

      series.amount = series.typed_income? ? -magnitude : magnitude
      changed << "amount"
      nil
    end

    def apply_account(series, params, changed)
      return nil unless params.key?("account_name")

      account, error = resolve_writable_account(params["account_name"])
      return error if error

      series.account = account
      changed << "account"
      nil
    end

    # A destination is what makes a bill a transfer (the model derives its
    # kind from it), so a plain bill given one becomes a payment into that
    # account. Income pays into nothing.
    def apply_destination_account(series, params, changed)
      return nil unless params.key?("destination_account_name")

      if series.typed_income?
        return { error: "#{series.display_name} is income and cannot pay into an account", hint: "Do not retry; create a bill for the payment instead." }
      end

      destination, error = resolve_writable_account(params["destination_account_name"])
      return error if error

      series.destination_account = destination
      changed << "destination_account"
      nil
    end

    def apply_category(series, params, changed)
      return nil unless params.key?("category_name")

      name = params["category_name"]
      if name == "Uncategorized"
        series.category_id = nil
        changed << "category"
        return nil
      end

      # Category namesakes cannot exist: names are unique per family
      # (index_categories_on_family_id_and_name), so find_by is unambiguous.
      category = family.categories.find_by(name: name)
      if category.nil?
        return {
          error: "No category named #{name.inspect}",
          hint: "Call get_categories and retry once with the exact category name."
        }
      end

      series.category = category
      changed << "category"
      nil
    end

    # The stored value the UI's own Pause writes is "inactive"; "paused" is
    # the user-facing word for that state.
    def apply_status(series, params, changed)
      return nil unless params.key?("status")

      case params["status"]
      when "active" then series.status = "active"
      when "paused" then series.status = "inactive"
      else
        return {
          error: "#{params["status"].inspect} is not a status this tool can set",
          hint: "Use active or paused."
        }
      end
      changed << "status"
      nil
    end

    # An AI-applied cadence is user intent by proxy: pin it so detection
    # cannot quietly move it back, exactly as the edit dialog does.
    def apply_schedule(series, params, changed)
      companions = %w[due_day_of_month second_due_day_of_month weekday month_of_year due_on interval interval_unit].select { |key| params.key?(key) }

      once = RecurringTransaction::FrequencyPreset::ONCE
      due_on = nil
      if params.key?("due_on")
        due_on = begin
          Date.iso8601(params["due_on"].to_s)
        rescue Date::Error
          return { error: "due_on is not a valid date", hint: "Use YYYY-MM-DD." }
        end
      end

      # A one-off's date is its whole schedule, so due_on alone moves it.
      frequency = params["frequency"]
      frequency ||= once if due_on && RecurringTransaction::FrequencyPreset.detect(series).key == once

      if due_on && frequency.present? && frequency != once
        return {
          error: "due_on applies to frequency once only",
          hint: "Use due_day_of_month or weekday for a repeating bill, or update_bill_payment to move one payment."
        }
      end

      if frequency.nil?
        # Day details without a cadence would be silently dropped; a financial
        # write is the wrong place to guess which cadence they belong to.
        if companions.any?
          return {
            error: "#{companions.to_sentence} need frequency alongside them",
            hint: "Pass frequency too (get_bill_details shows the current one)."
          }
        end
        return nil
      end

      # Same contract as create_bill: an unrecognized cadence is rejected, not
      # guessed around, and the other edits in this call are not saved with it.
      unless frequency.to_s.presence_in(FREQUENCIES)
        return {
          error: "#{frequency} is not a frequency this app recognizes",
          hint: "Use one of: #{FREQUENCIES.join(', ')}."
        }
      end

      if frequency == RecurringTransaction::FrequencyPreset::INTERVAL && !(params.key?("interval") && params.key?("interval_unit"))
        return { error: "frequency interval needs interval and interval_unit", hint: "e.g. interval 3, interval_unit monthly." }
      end

      applied = RecurringTransaction::FrequencyPreset.apply(
        series,
        preset: frequency,
        day_of_month: params["due_day_of_month"],
        second_day_of_month: params["second_due_day_of_month"],
        weekday: params["weekday"],
        month_of_year: params["month_of_year"],
        interval: params["interval"],
        interval_unit: params["interval_unit"],
        once_on: due_on
      )

      # A refused cadence (a paid one-off's date, say) is reported, not saved
      # around: the save below would clear the error and drop the change.
      if series.errors.any?
        return {
          error: series.errors.full_messages.to_sentence,
          hint: "Fix the named fields and retry once."
        }
      end

      if applied
        series.pin_schedule
        changed << "schedule"
      end
      nil
    end

    # The edit dialog's installment count: an installment plan ends after that
    # many payments (RecurringTransactionsController#update sets the same).
    def apply_installment_count(series, params, changed)
      return nil unless params.key?("installment_count")

      unless series.typed_installment?
        return { error: "installment_count applies to installment plans only", hint: "Pass bill_type installment with it." }
      end

      count = Integer(params["installment_count"].to_s, exception: false)
      if count.nil? || count < 2
        return { error: "installment_count must be a whole number of at least 2", hint: "Pass the plan's total number of payments." }
      end

      series.end_after_count = count
      series.end_mode = "after_count"
      series.anchor_date ||= series.last_occurrence_date
      changed << "installment_count"
      nil
    end
end

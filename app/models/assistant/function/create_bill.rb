class Assistant::Function::CreateBill < Assistant::Function
  self.changes_data = true

  include Assistant::Function::BillsSupport

  class << self
    def name
      "create_bill"
    end

    def description
      <<~INSTRUCTIONS
        Create a bill, subscription, installment plan or income schedule for the user.

        Rules:
        - amount is always a positive magnitude; set is_income true for income and the
          app derives the sign. Never pass a negative amount.
        - account_name must exactly match a name returned by get_accounts. Omit it to
          create the bill without an account.
        - destination_account_name makes the bill a transfer from account_name into
          that account, such as a payment to a loan or card: each payment lowers its
          balance. A planned debt payment is such a bill on the debt's account.
        - currency is the ISO code the bill is charged in, such as COP; omitted, it is
          the currency of account_name, else the family's.
        - category_name must exactly match a name returned by get_categories.
        - first_due_on seeds the schedule: its day of month (or weekday for weekly
          cadences) becomes the recurring due day. frequency "once" is a single
          occurrence on first_due_on and does not repeat.

        Confirm the details with the user before calling this.
      INSTRUCTIONS
    end
  end

  def strict_mode?
    false
  end

  def params_schema
    build_schema(
      required: %w[name amount first_due_on],
      properties: {
        name: { type: "string", description: "What the user calls this bill." },
        amount: { type: "number", minimum: 0.01, description: "Positive magnitude per occurrence." },
        currency: { type: "string", description: "ISO 4217 code of the amount, e.g. COP. Default: the paying account's currency." },
        first_due_on: { type: "string", description: "Next due date, YYYY-MM-DD." },
        frequency: {
          type: "string",
          enum: RecurringTransaction::FrequencyPreset::PRESETS,
          description: "Cadence (default monthly)."
        },
        is_income: { type: "boolean", description: "True for a paycheck/income schedule." },
        bill_type: {
          type: "string", enum: %w[bill subscription installment],
          description: "Kind of obligation (ignored for income)."
        },
        account_name: { type: "string", description: "Exact account name from get_accounts." },
        destination_account_name: { type: "string", description: "Exact name of the account this bill pays into, from get_accounts. Needs account_name." },
        category_name: { type: "string", description: "Exact category name from get_categories." },
        autopay: { type: "boolean" },
        payment_url: { type: "string", description: "Where this bill gets paid." },
        notes: { type: "string" },
        bank_reference: { type: "string", description: BANK_REFERENCE_DESCRIPTION },
        reference_only: { type: "boolean", description: REFERENCE_ONLY_DESCRIPTION }
      }
    )
  end

  def progress_label(params = {})
    name = progress_text(progress_param(params, "name"))
    if ActiveModel::Type::Boolean.new.cast(progress_param(params, "is_income"))
      name ? progress_t(:progress_income_named, name:) : progress_t(:progress_income)
    else
      name ? progress_t(:progress_named, name:) : progress_t
    end
  end

  def call(params = {})
    return recurring_disabled_result if recurring_disabled?

    is_income, income_error = resolve_boolean(params, "is_income")
    return income_error if income_error

    autopay, autopay_error = resolve_boolean(params, "autopay")
    return autopay_error if autopay_error

    account, account_error = resolve_account(params["account_name"])
    return account_error if account_error

    destination, destination_error = resolve_destination(params["destination_account_name"], account:, is_income:)
    return destination_error if destination_error

    category, category_error = resolve_category(params["category_name"])
    return category_error if category_error

    frequency, frequency_error = resolve_frequency(params["frequency"])
    return frequency_error if frequency_error

    currency, currency_error = resolve_currency(params["currency"])
    return currency_error if currency_error

    series = RecurringTransaction::DeclaredBill.new(
      family: family,
      user: user,
      attrs: {
        name: params["name"],
        amount: params["amount"],
        currency: currency,
        first_due_on: params["first_due_on"],
        frequency_preset: frequency,
        is_income: is_income,
        account_id: account&.id,
        destination_account_id: destination&.id,
        payment_url: params["payment_url"],
        autopay: autopay,
        notes: params["notes"],
        bank_reference: params["bank_reference"],
        reference_only: params["reference_only"]
      }
    ).build

    if series.errors.none?
      series.category = category if category
      if !is_income && params["bill_type"].presence_in(%w[bill subscription installment])
        series.bill_type = params["bill_type"]
      end
    end

    unless series.errors.none? && RecurringTransaction::DeclaredBill.save(series)
      return {
        error: series.errors.full_messages.to_sentence,
        hint: "Fix the named fields and retry once."
      }
    end

    {
      created: true,
      bill: serialize_series(series),
      upcoming_due_dates: series.schedule.occurrences_between(Date.current, Date.current + 400).first(3).map(&:iso8601)
    }
  end

  private
    # An unrecognized cadence used to fall back to monthly. The enum word for a
    # once-a-year bill is "annual", so a model offering the equally natural
    # "yearly" turned a $600 premium into a $600 monthly commitment, twelve
    # times the real obligation, with no indication anything had been ignored.
    # A financial write is the wrong place to guess.
    def resolve_frequency(value)
      return [ "monthly", nil ] if value.blank?

      preset = value.to_s.presence_in(RecurringTransaction::FrequencyPreset::PRESETS)
      return [ preset, nil ] if preset

      [ nil, {
        error: "#{value} is not a frequency this app recognizes",
        hint: "Use one of: #{RecurringTransaction::FrequencyPreset::PRESETS.join(', ')}. " \
              "Omit it entirely for monthly."
      } ]
    end

    # DeclaredBill drops a code it does not know and falls back to the
    # account's currency, which for a COP amount on a CAD account is a bill
    # thousands of times too large, so an unknown code is refused here instead.
    def resolve_currency(code)
      return [ nil, nil ] if code.blank?

      [ Money::Currency.new(code.to_s.strip).iso_code, nil ]
    rescue Money::Currency::UnknownCurrencyError
      [ nil, {
        error: "#{code} is not a currency this app recognizes",
        hint: "Pass an ISO 4217 code such as USD or COP, or omit it for the paying account's currency."
      } ]
    end

    def resolve_account(name)
      return [ nil, nil ] if name.blank?

      resolve_writable_account(name)
    end

    # A transfer needs the account it is paid from, and income pays nothing.
    def resolve_destination(name, account:, is_income:)
      return [ nil, nil ] if name.blank?

      if is_income
        return [ nil, { error: "Income cannot pay into an account", hint: "Drop destination_account_name, or is_income." } ]
      end
      if account.nil?
        return [ nil, { error: "A bill paying into an account needs the account it is paid from", hint: "Pass account_name too." } ]
      end

      resolve_writable_account(name)
    end

    # Category namesakes cannot exist: names are unique per family
    # (index_categories_on_family_id_and_name), so find_by is unambiguous.
    def resolve_category(name)
      return [ nil, nil ] if name.blank?

      category = family.categories.find_by(name: name)
      return [ category, nil ] if category

      [ nil, {
        error: "No category named #{name.inspect}",
        hint: "Call get_categories and retry once with the exact category name."
      } ]
    end

    # The tool caller does not enforce params_schema, so a string "true" from
    # a loose MCP client would otherwise compare unequal to true and silently
    # flip a paycheck into a bill. An explicit allowlist, not
    # ActiveModel::Type::Boolean, because that cast reads every unrecognized
    # string as true, and a financial write is the wrong place to guess.
    TRUTHY_INPUTS = [ true, "true", "t", "1", 1 ].freeze
    FALSY_INPUTS = [ false, "false", "f", "0", 0 ].freeze

    def resolve_boolean(params, key)
      value = params[key]
      return [ false, nil ] if value.nil?

      normalized = value.is_a?(String) ? value.strip.downcase : value
      return [ true, nil ] if TRUTHY_INPUTS.include?(normalized)
      return [ false, nil ] if FALSY_INPUTS.include?(normalized)

      [ nil, {
        error: "#{key} must be true or false",
        hint: "Pass a JSON boolean, not #{value.inspect}."
      } ]
    end
end

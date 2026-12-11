# frozen_string_literal: true

# Renames an account, sets its current balance, and changes a loan's or
# credit card's terms: the change the account's edit form makes
# (AccountableResource#update): set_current_balance for the balance, the
# form's accountable fields as nested attributes, then one save that locks
# what it changed, in one transaction. A loan's edit holds its schedule lock,
# as LoansController does.
class Assistant::Function::UpdateAccount < Assistant::Function
  self.changes_data = true

  include Assistant::Function::AccountSupport

  # The accountable fields each edit form permits (LoansController,
  # CreditCardsController), but subtype.
  TERMS = {
    "Loan" => %w[rate_type interest_rate term_months initial_balance start_date down_payment
                 insurance_rate insurance_rate_type day_count_convention principal_only_transfers rate_changes],
    "CreditCard" => %w[available_credit minimum_payment apr annual_fee expiration_date statement_close_day due_day]
  }.freeze

  class << self
    def name
      "update_account"
    end

    def description
      <<~INSTRUCTIONS
        Set an account's current balance, rename it, or change a loan's or
        credit card's terms, as its edit form does. Pass only what changes.

        balance is what the account holds or owes today, in its own currency,
        with get_accounts' sign convention (a debt's outstanding amount is
        positive). Only manual accounts take a balance; a provider sets a
        synced account's. To change history instead, use set_opening_balance.

        terms, loan: rate_type (fixed, variable, adjustable), interest_rate
        (annual %), term_months, initial_balance (amount lent), start_date,
        down_payment, insurance_rate, insurance_rate_type
        (#{Loan::Insurance::RATE_TYPES.join(", ")}), day_count_convention
        (#{Loan::DAY_COUNT_CONVENTIONS.join(", ")}), principal_only_transfers,
        and for a variable loan rate_changes, the whole list of
        {effective_date, rate} rows after the change.
        terms, credit card: available_credit, minimum_payment, apr,
        annual_fee, expiration_date, statement_close_day, due_day.
        Dates are YYYY-MM-DD; null clears a field.
      INSTRUCTIONS
    end
  end

  def strict_mode?
    false
  end

  def params_schema
    build_schema(
      required: %w[account_id],
      properties: {
        account_id: { type: "string", description: "Account ID from get_accounts." },
        name: { type: "string", description: "New name." },
        balance: { type: "number", description: "Current balance, in the account's currency." },
        terms: { type: "object", description: "Loan or credit card fields to change; see the tool description." }
      }
    )
  end

  def progress_label(params = {})
    account = lookup_account_name(progress_param(params, "account_id"))
    has_balance = params.is_a?(Hash) && (params.key?("balance") || params.key?(:balance))
    has_name = params.is_a?(Hash) && (params.key?("name") || params.key?(:name))
    has_terms = params.is_a?(Hash) && (params.key?("terms") || params.key?(:terms))

    if has_balance && !has_name && !has_terms
      account ? progress_t(:progress_balance_named, name: account) : progress_t(:progress_balance)
    elsif has_name && !has_balance && !has_terms
      account ? progress_t(:progress_rename_named, name: account) : progress_t(:progress_rename)
    else
      account ? progress_t(:progress_named, name: account) : progress_t
    end
  end

  def call(params = {})
    account = find_manageable_account(params["account_id"])
    return account_not_found(params["account_id"]) unless account

    name = params["name"].to_s.strip if params.key?("name")
    return error("invalid_name", "name cannot be blank.") if name == ""

    balance = nil
    if params.key?("balance")
      return error("linked_account", "#{account.name} is synced from a provider, which sets its balance.") if account.linked?

      balance = parse_balance(params["balance"])
      return error("invalid_balance", "balance must be a number.") unless balance
    end

    terms = nil
    if params.key?("terms")
      terms, terms_error = resolve_terms(account, params["terms"])
      return terms_error if terms_error
    end

    return error("nothing_to_change", "Pass name, balance or terms.") if name.nil? && balance.nil? && terms.nil?

    before = summary(account)
    failure = nil

    with_schedule_lock(account) do
      Account.transaction(requires_new: true) do
        if balance && balance != account.balance
          result = account.set_current_balance(balance)
          unless result.success?
            failure = result.error
            raise ActiveRecord::Rollback
          end
        end

        account.name = name if name
        account.accountable_attributes = terms.merge("id" => account.accountable.id) if terms
        unless account.save
          failure = (account.errors.full_messages + account.accountable.errors.full_messages).uniq.to_sentence
          raise ActiveRecord::Rollback
        end
        account.lock_saved_attributes!
      rescue ActiveRecord::RecordInvalid => e
        failure = e.record.errors.full_messages.to_sentence
        raise ActiveRecord::Rollback
      end
    end

    return error("update_failed", failure) if failure

    { success: true, before: before, after: summary(account.reload) }
  end

  private
    def resolve_terms(account, raw)
      allowed = TERMS[account.accountable_type]
      return [ nil, error("no_terms", "#{account.name} is a #{account.accountable_type}; only loans and credit cards have terms.") ] unless allowed
      return [ nil, error("invalid_terms", "terms must be an object.") ] unless raw.is_a?(Hash) && raw.any?

      unknown = raw.keys.map(&:to_s) - allowed
      return [ nil, error("invalid_terms", "Unknown terms: #{unknown.join(", ")}. Allowed: #{allowed.join(", ")}.") ] if unknown.any?

      terms = raw.to_h.transform_keys(&:to_s)
      if terms.key?("rate_changes")
        return [ nil, error("invalid_terms", "rate_changes must be a list of {effective_date, rate}.") ] unless terms["rate_changes"].is_a?(Array)

        # The form sends the schedule it rendered, so rows a provider added
        # since are kept; this one renders the schedule as it is now.
        terms["rate_schedule_snapshot"] = account.accountable.rate_schedule_snapshot
      end

      [ terms, nil ]
    end

    def with_schedule_lock(account, &block)
      if account.accountable.is_a?(Loan)
        account.accountable.with_schedule_lock do
          account.reload
          block.call
        end
      else
        block.call
      end
    end

    def summary(account)
      {
        id: account.id,
        name: account.name,
        balance: account.balance.to_s,
        balance_formatted: account.balance_money.format,
        currency: account.currency,
        terms: (account.accountable.slice(*TERMS[account.accountable_type] - %w[rate_changes]).merge(rate_changes_summary(account)) if TERMS[account.accountable_type])
      }.compact
    end

    def rate_changes_summary(account)
      return {} unless account.accountable.is_a?(Loan)

      { "rate_changes" => account.accountable.variable_rate_schedule || {} }
    end

    def parse_balance(value)
      return nil if value.nil? || value.is_a?(TrueClass) || value.is_a?(FalseClass)

      number = BigDecimal(value.to_s, exception: false)
      number if number&.finite?
    end
end

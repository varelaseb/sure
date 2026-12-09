# frozen_string_literal: true

# Renames an account and/or sets its current balance, the change the account's
# edit form makes (AccountableResource#update): set_current_balance for the
# balance, then one save that locks what it changed, in one transaction.
class Assistant::Function::UpdateAccount < Assistant::Function
  include Assistant::Function::AccountSupport

  class << self
    def name
      "update_account"
    end

    def description
      <<~INSTRUCTIONS
        Set an account's current balance or rename it, as its edit form does.
        Pass only what changes.

        balance is what the account holds or owes today, in its own currency,
        with get_accounts' sign convention (a debt's outstanding amount is
        positive). Only manual accounts take a balance; a provider sets a
        synced account's. To change history instead, use set_opening_balance.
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
        balance: { type: "number", description: "Current balance, in the account's currency." }
      }
    )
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

    return error("nothing_to_change", "Pass name or balance.") if name.nil? && balance.nil?

    before = summary(account)
    failure = nil

    Account.transaction(requires_new: true) do
      if balance && balance != account.balance
        result = account.set_current_balance(balance)
        unless result.success?
          failure = result.error
          raise ActiveRecord::Rollback
        end
      end

      account.name = name if name
      unless account.save
        failure = account.errors.full_messages.to_sentence
        raise ActiveRecord::Rollback
      end
      account.lock_saved_attributes!
    end

    return error("update_failed", failure) if failure

    { success: true, before: before, after: summary(account.reload) }
  end

  private
    def summary(account)
      { id: account.id, name: account.name, balance: account.balance.to_s, balance_formatted: account.balance_money.format, currency: account.currency }
    end

    def parse_balance(value)
      return nil if value.nil? || value.is_a?(TrueClass) || value.is_a?(FalseClass)

      number = BigDecimal(value.to_s, exception: false)
      number if number&.finite?
    end
end

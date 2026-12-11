# frozen_string_literal: true

# Disables an account, the change the accounts page's Disable makes
# (AccountsController#toggle_active). No tool deletes an account.
class Assistant::Function::DisableAccount < Assistant::Function
  self.changes_data = true

  include Assistant::Function::AccountSupport

  class << self
    def name
      "disable_account"
    end

    def description
      <<~INSTRUCTIONS
        Disable an account the user asks to remove or no longer uses. Its
        history is kept, and the user can enable it again from the Accounts
        page in Settings; say so in the answer. Accounts are never deleted.
      INSTRUCTIONS
    end
  end

  def params_schema
    build_schema(
      required: %w[account_id],
      properties: {
        account_id: { type: "string", description: "Account ID from get_accounts." }
      }
    )
  end

  def progress_label(params = {})
    name = lookup_account_name(progress_param(params, "account_id"))
    name ? progress_t(:progress_named, name:) : progress_t
  end

  def call(params = {})
    account = find_manageable_account(params["account_id"])
    return account_not_found(params["account_id"]) unless account

    if account.disabled?
      return { success: true, changed: false, account: summary(account), message: "#{account.name} was already disabled." }
    end

    account.disable!

    { success: true, changed: true, account: summary(account), message: "#{account.name} is disabled. It can be enabled again from the Accounts page in Settings." }
  end

  private
    def summary(account)
      { id: account.id, name: account.name, status: account.status }
    end
end

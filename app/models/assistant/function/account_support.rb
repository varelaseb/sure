# frozen_string_literal: true

# Shared lookup for the tools that change an account. Managing an account is
# the owner's or a full_control share's, the same tier the account page's
# set_manageable_account checks (AccountPolicy#update?), which writable_by holds.
module Assistant::Function::AccountSupport
  private
    def find_manageable_account(id)
      return nil unless valid_uuid?(id)

      family.accounts.where.not(status: :pending_deletion).writable_by(user).find_by(id: id)
    end

    def account_not_found(id)
      error("not_found", "No account with id '#{id}' that you can manage. Call get_accounts for ids.")
    end

    def error(key, message)
      { success: false, error: key, message: message }
    end
end

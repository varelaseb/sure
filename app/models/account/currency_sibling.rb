# frozen_string_literal: true

# An account's other side in another currency, as a card's dollar account
# beside its peso account: the family's accounts of the account's kind at
# `bank` that fit the statement's last four digits must be exactly the account
# in its currency and one account in another, in `currency` when given.
# Anything ambiguous on either side gives none.
class Account::CurrencySibling
  def self.find(account, bank:, last4:, currency: nil)
    new(account, bank:, last4:).find(currency)
  end

  def initialize(account, bank:, last4:)
    @account = account
    @bank = bank.to_s.downcase.squish
    digits = last4.to_s.gsub(/\D/, "").last(4)
    @last4 = digits if digits.length == 4
  end

  def find(currency = nil)
    return if @bank.blank?

    pinned = @last4.present? && shown_last4s(@account).include?(@last4)
    scope = @account.family.accounts.visible.where(accountable_type: @account.accountable_type)
    scope = scope.where(currency: [ @account.currency, currency ]) if currency
    own, other = scope.select { at_bank?(_1) && fits_last4?(_1, pinned:) }.partition { _1.currency == @account.currency }
    other.sole if own == [ @account ] && other.one?
  end

  private
    def at_bank?(candidate)
      [ candidate.name, candidate.institution_name ].compact.join(" ").downcase.include?(@bank)
    end

    # A name's four-digit groups, read as the card's last four digits.
    def shown_last4s(candidate)
      candidate.name.to_s.scan(/(?<!\d)\d{4}(?!\d)/)
    end

    # An account fits the statement's last four when its name shows them, or shows no four digits
    # while the account's own name does not show them either (`pinned`).
    def fits_last4?(candidate, pinned:)
      return true if @last4.nil?

      shown = shown_last4s(candidate)
      shown.include?(@last4) || (shown.empty? && !pinned)
    end
end

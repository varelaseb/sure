class UI::Account::ActivityDate < ApplicationComponent
  attr_reader :account, :data

  delegate :date, :entries, :balance, :projected_balance_values, :transfers, :split_parents, to: :data

  def initialize(account:, data:)
    @account = account
    @data = data
  end

  def id
    dom_id(account, "entries_#{date}")
  end

  def broadcast_channel
    account
  end

  # Scheduled (future-dated) entries have no Balance row yet -- see
  # Entry#scheduled?. `projected_balance_values` estimates one from the
  # account's current balance plus scheduled entries through this date.
  # Any other date without a Balance row (e.g. a pre-anchor gap) keeps the
  # historical zero rather than showing today's balance as that date's
  # end-of-day balance.
  # The date's end balance at each value, as DS::ValuePair takes it.
  def end_balance_values
    return balance.end_balance_values if balance
    return projected_balance_values if projected_balance_values

    ExchangeRate.at_each_value { Money.new(0, account.currency) }
  end

  def projected?
    balance.nil? && projected_balance_values.present?
  end

  def broadcast_refresh!
    Turbo::StreamsChannel.broadcast_replace_to(
      broadcast_channel,
      target: id,
      renderable: self,
      layout: false
    )
  end
end

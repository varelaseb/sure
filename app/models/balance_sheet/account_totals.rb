class BalanceSheet::AccountTotals
  # `value` is the primary value (ExchangeRate::VALUES) each row's
  # converted_balance reads; each row keeps both.
  def initialize(family, user: nil, sync_status_monitor:, value: :conservative)
    @family = family
    @user = user
    @sync_status_monitor = sync_status_monitor
    @value = value
  end

  def asset_accounts
    @asset_accounts ||= account_rows.filter { |t| t.classification == "asset" }
  end

  def liability_accounts
    @liability_accounts ||= account_rows.filter { |t| t.classification == "liability" }
  end

  private
    attr_reader :family, :user, :sync_status_monitor, :value

    # converted_balances: the balance in the family currency at each value
    # (ExchangeRate.at_each_value); `value` is the primary one.
    AccountRow = Data.define(:account, :converted_balances, :value, :is_syncing, :included_in_finances, :exclude_from_reports) do
      def converted_balance = converted_balances.fetch(value)
      def converted_balance_at(value) = converted_balances.fetch(value.to_sym)
      def syncing? = is_syncing
      def included_in_finances? = included_in_finances
      # Whether this account is excluded from financial reports, dashboards,
      # and exports.
      def exclude_from_reports? = exclude_from_reports

      # Allows Rails path helpers to generate URLs from the wrapper
      def to_param = account.to_param
      delegate_missing_to :account
    end

    def visible_accounts
      @visible_accounts ||= begin
        scope = family.accounts.visible.with_attached_logo
                  .includes(
                    :account_shares,
                    :accountable,
                    :plaid_account,
                    :simplefin_account,
                    account_providers: :provider
                  )
        scope = scope.accessible_by(user) if user
        scope
      end
    end

    def finance_account_ids
      @finance_account_ids ||= if user
        family.accounts.included_in_finances_for(user).pluck(:id).to_set
      else
        nil
      end
    end

    # Wraps each account in an AccountRow with its converted balance and sync status.
    def account_rows
      @account_rows ||= accounts.map do |account|
        AccountRow.new(
          account: account,
          converted_balances: ExchangeRate.at_each_value { |value| converted_balance_for(account, value) },
          value: value,
          is_syncing: sync_status_monitor.account_syncing?(account),
          included_in_finances: finance_account_ids.nil? || finance_account_ids.include?(account.id),
          exclude_from_reports: account.exclude_from_reports?
        )
      end
    end

    # Returns the cache key for storing visible account IDs, invalidated on data updates.
    def cache_key
      shares_version = user ? AccountShare.where(user: user).maximum(:updated_at)&.to_i : nil
      family.build_cache_key(
        [ "balance_sheet_account_ids", user&.id, shares_version ].compact.join("_"),
        invalidate_on_data_updates: true
      )
    end

    # Loads visible accounts, caching their IDs to speed up subsequent requests.
    # On cache miss, loads records once and writes IDs; on hit, filters by cached IDs.
    def accounts
      @accounts ||= begin
        ids = Rails.cache.read(cache_key)

        if ids
          visible_accounts.where(id: ids).to_a
        else
          records = visible_accounts.to_a
          Rails.cache.write(cache_key, records.map(&:id))
          records
        end
      end
    end

    # Batch-fetches today's market rates for the accounts' foreign currencies.
    # @return [Hash{String => Numeric}] currency code to rate mapping
    def market_rates
      @market_rates ||= begin
        foreign_currencies = accounts.filter_map { |a| a.currency if a.currency != family.currency }
        ExchangeRate.rates_for(foreign_currencies, to: family.currency, date: Date.current, value: :market)
      end
    end

    # Converts an account's balance at `value` to the family's currency using
    # pre-fetched exchange rates.
    # An account in a currency with no rate at all converts to 0, so it is
    # left out of every total rather than counted at 1; its row still
    # shows its own balance, and the page says the currency is missing.
    # @return [BigDecimal] balance in the family's currency
    def converted_balance_for(account, value)
      balance = account.balance_at(value)
      return balance if account.currency == family.currency

      market_rate = market_rates[account.currency]
      return BigDecimal(0) unless market_rate

      balance * ExchangeRate.sure_rate(market_rate, from: account.currency, to: family.currency, owed: account.liability?, value: value)
    end
end

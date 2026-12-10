Balance::BalanceData = Struct.new(
  :account, :date, :currency, :balance, :cash_balance,
  :start_cash_balance, :start_non_cash_balance,
  :cash_inflows, :cash_outflows,
  :non_cash_inflows, :non_cash_outflows,
  :cash_adjustments, :non_cash_adjustments,
  :net_market_flows, :flows_factor,
  :holdings_valued_at_parity,
  :market_start_balance, :market_end_balance, :market_end_cash_balance, :market_net_market_flows,
  keyword_init: true
) do
  # False unless the calculator says a holding was valued at 1:1.
  def initialize(holdings_valued_at_parity: false, **attributes)
    super
  end

  # As the balances table's generated columns of the same names compute them.
  def start_balance
    start_cash_balance + start_non_cash_balance
  end

  def end_cash_balance
    start_cash_balance + (cash_inflows - cash_outflows) * flows_factor + cash_adjustments
  end

  def end_balance
    end_cash_balance + start_non_cash_balance + (non_cash_inflows - non_cash_outflows) * flows_factor +
      net_market_flows + non_cash_adjustments
  end

  # Keeps `market`'s figures, the same day's balance at the market value,
  # beside this one's where they differ (MarketValued).
  def keep_market_values(market)
    self.market_start_balance = market.start_balance unless market.start_balance == start_balance
    self.market_end_balance = market.end_balance unless market.end_balance == end_balance
    self.market_end_cash_balance = market.end_cash_balance unless market.end_cash_balance == end_cash_balance
    self.market_net_market_flows = market.net_market_flows unless market.net_market_flows == net_market_flows
  end
end

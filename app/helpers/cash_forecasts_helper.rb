module CashForecastsHelper
  def cash_forecast_chart_data(forecast)
    forecast.months.map do |month|
      {
        index: month.index,
        label: l(month.starts_on, format: "%B %Y"),
        short_label: l(month.starts_on, format: "%b"),
        in: month.money_in.amount.to_f,
        out: month.money_out.amount.to_f,
        end: month.cash_at_end.amount.to_f,
        short: month.short?,
        in_text: format_money(month.money_in),
        out_text: format_money(month.money_out),
        end_text: format_money(month.cash_at_end)
      }
    end
  end
end

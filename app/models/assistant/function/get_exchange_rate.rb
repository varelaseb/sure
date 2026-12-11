# frozen_string_literal: true

# The rate the app converts between two currencies with, the one every
# converted total in the app uses (ExchangeRate.find_or_fetch_rate).
class Assistant::Function::GetExchangeRate < Assistant::Function
  self.changes_data = false

  class << self
    def name
      "get_exchange_rate"
    end

    def description
      <<~INSTRUCTIONS
        Get the app's exchange rate from one currency to another, on a date or
        today. Use it to convert an amount the way the app's own totals do.
      INSTRUCTIONS
    end
  end

  def strict_mode?
    false
  end

  def params_schema
    build_schema(
      required: %w[from to],
      properties: {
        from: { type: "string", description: "ISO currency code, e.g. USD." },
        to: { type: "string", description: "ISO currency code, e.g. EUR." },
        date: { type: "string", description: "YYYY-MM-DD. Defaults to today." }
      }
    )
  end

  def progress_label(params = {})
    from = progress_currency(progress_param(params, "from"))
    to = progress_currency(progress_param(params, "to"))
    from && to ? progress_t(:progress_named, from:, to:) : progress_t
  end

  def call(params = {})
    from = params["from"].to_s.strip.upcase
    to = params["to"].to_s.strip.upcase
    begin
      [ from, to ].each { |code| Money::Currency.new(code) }
    rescue Money::Currency::UnknownCurrencyError
      return { error: "from and to must be ISO currency codes" }
    end

    date = Date.current
    if params["date"].present?
      date = begin
        Date.iso8601(params["date"].to_s)
      rescue Date::Error
        return { error: "date must be YYYY-MM-DD" }
      end
    end

    return { from: from, to: to, date: date.iso8601, rate: "1" } if from == to

    rate = ExchangeRate.find_or_fetch_rate(from: from, to: to, date: date)
    return { error: "The app has no #{from} to #{to} rate on or before #{date.iso8601}." } unless rate

    { from: from, to: to, date: rate.date.iso8601, rate: rate.rate.to_s }
  end
end

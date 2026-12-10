class ExchangeRate < ApplicationRecord
  include Provided

  # Part of the cache key of every cached figure converted into the family
  # currency. Those keys follow entries and syncs, not the conversion rule, so
  # a change to the rule bumps this or old figures outlive the deploy.
  # "fx2": a missing rate leaves an amount out rather than counting it at 1.
  # "fx3": CAD/COP converts at Sure's rate (.sure_rate).
  # "fx4": every pair converts at Sure's rate, owed amounts at OWED_DIVISOR.
  # "fx5": each key names the value its figure is worked out at.
  CONVERSION_CACHE_VERSION = "fx5"

  # Sure's rate is the stored market rate divided by one of these
  # (docs/specs/currency-conversion.spec.html#formula).
  OWNED_DIVISOR = BigDecimal("1.1")
  OWED_DIVISOR = BigDecimal("0.9")

  # The two values of every converted amount; a user picks which is primary
  # (User#converted_amounts).
  VALUES = %w[conservative market].freeze

  # Which of VALUES `user` reads first: their pick, conservative with no user
  # (docs/specs/currency-conversion.spec.html#rule-primary).
  def self.primary_value_of(user)
    user ? user.primary_value : :conservative
  end

  def self.market_value?(value)
    value = value.to_s
    raise ArgumentError, "unknown conversion value: #{value.inspect}" unless VALUES.include?(value)

    value == "market"
  end

  # A figure at each of VALUES, `{ conservative: ..., market: ... }`, from
  # the block given each value as a symbol; DS::ValuePair draws it.
  def self.at_each_value
    VALUES.to_h { |value| [ value.to_sym, yield(value.to_sym) ] }
  end

  # The part of a cached converted figure's key naming the conversion rule
  # and `value`, one of VALUES, the value it is worked out at, so a figure is
  # kept at each value and switching the primary rebuilds nothing.
  def self.conversion_cache_key(value)
    market_value?(value) # rejects an unknown value
    "#{CONVERSION_CACHE_VERSION}-#{value}"
  end

  # The rate a conversion Sure looks up uses, from the stored market rate
  # (docs/specs/currency-conversion.spec.html#boundary-conversion-rate).
  # Stored rows stay market, so every lookup applies this as it reads, never a
  # caller; a caller only states facts about the amount:
  # - owed: it belongs to a liability account (Account#liability?).
  # - debt_payment: it is money paid into a liability account, which reads
  #   the owed rate the other way, market x OWED_DIVISOR (#where-transfer).
  # - family_currency: the amount is on its way into a family figure, held in
  #   this currency. A leg into any other currency is converted again before
  #   that figure shows it, so it stays market and the disadvantage applies
  #   once, on the leg into the family currency (#where-once).
  # - value: which of the amount's two values the caller wants, one of VALUES
  #   (docs/specs/currency-conversion.spec.html#primary): :market reads the market rate, :conservative the rate above.
  # A rate typed by the user or given by a provider for one amount is not
  # looked up and never passes through here.
  def self.sure_rate(market_rate, from:, to:, owed: false, debt_payment: false, family_currency: nil, value: :conservative)
    return market_rate if market_value?(value) || market_rate.nil? || from == to || (family_currency && to != family_currency)
    return market_rate.to_d * OWED_DIVISOR if debt_payment

    market_rate.to_d / (owed ? OWED_DIVISOR : OWNED_DIVISOR)
  end

  # .sure_rate in SQL. Arguments are SQL expressions (column names or named
  # binds), as for .rate_sql; `owed` is true, false, or a boolean SQL
  # expression such as "accounts.classification = 'liability'", and
  # `family_currency` an SQL expression, so a query carries each row's own.
  # A NULL market rate stays NULL. `value` is as .sure_rate takes it.
  def self.sure_rate_sql(market_rate, from:, to:, owed: false, family_currency: nil, value: :conservative)
    return "(#{market_rate})" if market_value?(value)

    divisor = case owed
    when true then OWED_DIVISOR.to_s("F")
    when false, nil then OWNED_DIVISOR.to_s("F")
    else "(CASE WHEN #{owed} THEN #{OWED_DIVISOR.to_s("F")} ELSE #{OWNED_DIVISOR.to_s("F")} END)"
    end
    into_family = family_currency ? " AND #{to} = #{family_currency}" : ""
    "(CASE WHEN #{from} <> #{to}#{into_family} THEN (#{market_rate}) / #{divisor} ELSE (#{market_rate}) END)"
  end

  # SQL truth of "this row's account is a liability", for sure_rate_sql's
  # `owed`, given the accounts table's alias.
  def self.owed_sql(accounts = "accounts")
    "#{accounts}.classification = 'liability'"
  end

  # SQL for the family currency of the row's account, for sure_rate_sql's
  # `family_currency`, given the accounts table's alias.
  def self.family_currency_sql(accounts = "accounts")
    "(SELECT families.currency FROM families WHERE families.id = #{accounts}.family_id)"
  end

  validates :from_currency, :to_currency, :date, :rate, presence: true
  validates :date, uniqueness: { scope: %i[from_currency to_currency] }
  validate :rate_must_convert_amounts, if: -> { rate.present? }

  # A rate multiplies an amount into another currency, so only a finite,
  # positive number is usable. A zero turns every converted balance into zero
  # (we-promise/sure#1187); negative, NaN or infinite rates are just as wrong.
  #
  # The chk_exchange_rates_rate_positive database constraint enforces the same
  # rule for writes that skip validations, such as the importer's upsert_all.
  def self.valid_rate?(value)
    number = value.is_a?(Numeric) ? value : BigDecimal(value.to_s)
    number.finite? && number.positive?
  rescue ArgumentError, TypeError
    false
  end

  # Part of the cache key of figures that depend on which rates are stored: a
  # rate stored later can complete a total that left an amount out. Keeps the
  # fractional seconds so a rate stored within the same second as the previous
  # one still changes the key. Works on a scope too
  # (`where(to_currency: ...).updated_at_version`). It is deliberately not named
  # `cache_version`: on a relation that name resolves to Rails' collection
  # version, which also counts every matching row.
  def self.updated_at_version
    maximum(:updated_at)&.to_f
  end

  private
    def rate_must_convert_amounts
      errors.add(:rate, :greater_than, count: 0) unless self.class.valid_rate?(rate)
    end
end

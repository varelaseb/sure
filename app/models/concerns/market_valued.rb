# A figure Sure materializes with a conversion keeps its market value beside
# it, in `market_<column>`, NULL where it equals the stored (conservative)
# value, so switching which value is primary needs no rebuild
# (docs/specs/currency-conversion.spec.html#where-everywhere). Readers pick a
# value, one of ExchangeRate::VALUES, as Current.primary_value gives it.
module MarketValued
  extend ActiveSupport::Concern

  class_methods do
    def market_valued(*columns)
      market_valued_columns.concat(columns.map(&:to_s))

      columns.each do |column|
        define_method("#{column}_at") do |value|
          market = self["market_#{column}"] if ExchangeRate.market_value?(value)
          market.nil? ? self[column] : market
        end

        define_method("#{column}_money_at") do |value|
          amount = public_send("#{column}_at", value)
          Money.new(amount, currency) unless amount.nil?
        end

        # Both values as Money, as DS::ValuePair takes them.
        define_method("#{column}_values") do
          ExchangeRate.at_each_value { |value| public_send("#{column}_money_at", value) }
        end
      end
    end

    def market_valued_columns
      @market_valued_columns ||= []
    end

    # SQL for `column` of the row `table` names, at `value`.
    def column_at_sql(column, value, table: table_name)
      column = column.to_s
      raise ArgumentError, "#{name}.#{column} keeps no market value" unless market_valued_columns.include?(column)

      ExchangeRate.market_value?(value) ? "COALESCE(#{table}.market_#{column}, #{table}.#{column})" : "#{table}.#{column}"
    end
  end
end

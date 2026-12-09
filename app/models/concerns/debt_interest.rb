# A loan's or card's interest settings: its rate rule, the day of the month the
# interest is charged, and whether Sure adds the charge itself.
#
# Prototype storage: the settings ride in the accountable's locked_attributes
# JSON so the prototype needs no migration. Each includer names its fixed
# yearly rate column through `fixed_yearly_rate_attribute`.
module DebtInterest
  extend ActiveSupport::Concern

  RULES = %w[fixed colombia_usury].freeze

  Rate = Data.define(:rule, :yearly_rate, :monthly_rate, :usury_month)

  SETTINGS = %w[interest_rule interest_day interest_added_by_sure].freeze

  included do
    validates :interest_rule, inclusion: { in: RULES }, allow_blank: true
    validates :interest_day, numericality: { only_integer: true, greater_than_or_equal_to: 1, less_than_or_equal_to: 31 }, allow_blank: true
  end

  SETTINGS.each do |setting|
    define_method("#{setting}=") do |value|
      self.locked_attributes = (locked_attributes || {}).merge(setting => value.presence)
    end
  end

  def interest_rule
    locked_attributes&.dig("interest_rule").presence
  end

  def interest_day
    locked_attributes&.dig("interest_day").presence&.to_i
  end

  def interest_added_by_sure
    ActiveModel::Type::Boolean.new.cast(locked_attributes&.dig("interest_added_by_sure")) || false
  end
  alias_method :interest_added_by_sure?, :interest_added_by_sure

  def fixed_yearly_rate
    public_send(self.class.fixed_yearly_rate_attribute)
  end

  def interest_settings?
    interest_rate_on(Date.current).present? && interest_day.present?
  end

  # The rate a charge dated `date` uses: a fixed yearly rate's twelfth, or the
  # month's usury rate compounded down to a month.
  def interest_rate_on(date)
    case interest_rule
    when "fixed"
      return if fixed_yearly_rate.blank?
      Rate.new(rule: "fixed", yearly_rate: fixed_yearly_rate, monthly_rate: fixed_yearly_rate / 100 / 12, usury_month: nil)
    when "colombia_usury"
      usury = ColombiaUsuryRate.for(date)
      usury && Rate.new(rule: "colombia_usury", yearly_rate: usury.effective_yearly_rate,
                        monthly_rate: usury.monthly_rate, usury_month: usury.month)
    end
  end

  # The interest day in the month of `date`; a day past the month's end falls on its last day.
  def interest_date_in(date)
    date.change(day: [ interest_day, date.end_of_month.day ].min)
  end

  def next_interest_date(as_of: Date.current)
    this_month = interest_date_in(as_of)
    this_month >= as_of ? this_month : interest_date_in(as_of.next_month)
  end

  # What a charge on `date` comes to if the debt still owes what it owes now.
  def interest_on(date)
    rate = interest_rate_on(date)
    return unless rate

    owed = account.balance.to_d
    return Money.new(0, account.currency) unless owed.positive?

    Money.new((owed * rate.monthly_rate).round(Money::Currency.new(account.currency).default_precision || 2), account.currency)
  end

  class_methods do
    attr_reader :fixed_yearly_rate_attribute

    def fixed_yearly_rate_from(attribute)
      @fixed_yearly_rate_attribute = attribute
    end
  end
end

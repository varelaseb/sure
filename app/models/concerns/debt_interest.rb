# A loan's or card's interest settings: how its yearly rate is stated, the day
# of the month its interest falls due, and how that interest is paid. The
# yearly rate itself is the includer's own rate column, named with
# `yearly_rate_from` (a loan's interest_rate, a card's apr).
module DebtInterest
  extend ActiveSupport::Concern

  RATE_STATED_AS = %w[apr ea].freeze
  INTEREST_PAID = %w[monthly added bank].freeze

  MONTHS_PER_YEAR = BigDecimal("12")
  PERCENT = BigDecimal("100")
  # Digits kept when compounding an EA rate down to a month.
  EA_PRECISION = 20

  included do
    normalizes :interest_paid, with: ->(value) { value.presence }

    validates :rate_stated_as, inclusion: { in: RATE_STATED_AS }
    validates :interest_paid, inclusion: { in: INTEREST_PAID }, allow_nil: true
    validates :interest_day, numericality: { only_integer: true, greater_than_or_equal_to: 1, less_than_or_equal_to: 31 },
                             allow_nil: true
    validates :interest_day, presence: true, if: :interest_paid
    validate :yearly_rate_present_for_interest, if: :interest_paid

    before_save :stamp_interest_settings_saved_at,
                if: -> { will_save_change_to_interest_paid? || will_save_change_to_interest_day? }

    scope :interest_added, -> { where(interest_paid: "added") }

    # A change to how interest is paid, the rate or the day reaches the
    # Interest bill here; a change to the balance, after the account's sync.
    after_commit :refresh_interest_bill, on: %i[create update]
  end

  class_methods do
    attr_reader :yearly_rate_attribute

    def yearly_rate_from(attribute)
      @yearly_rate_attribute = attribute
    end
  end

  def yearly_rate
    public_send(self.class.yearly_rate_attribute)
  end

  # The yearly rate in force on `date`, as typed. A loan with recorded rate
  # changes overrides it, so its interest and its schedule agree.
  def yearly_rate_on(_date)
    yearly_rate
  end

  # Set up once its interest is paid one of the three ways, which needs a
  # rate and an interest day.
  def interest_settings?
    interest_paid.present?
  end

  def interest_added?
    interest_paid == "added"
  end

  # The first date interest can fall on: the day its settings were saved, on
  # the family's calendar.
  def interest_starts_on
    account.family.local_date(interest_settings_saved_at) if interest_settings_saved_at
  end

  # Each interest day from the one its settings were saved for through `as_of`.
  def interest_dates_through(as_of)
    starts_on = interest_starts_on
    return [] if starts_on.nil? || interest_day.nil?

    month = starts_on.beginning_of_month
    dates = []
    while month <= as_of
      date = interest_date_in(month)
      dates << date if date >= starts_on && date <= as_of
      month = month.next_month
    end
    dates
  end

  def rate_stated_as_ea?
    rate_stated_as == "ea"
  end

  # The month's rate, as a fraction, that a yearly percentage stated this
  # debt's way gives: APR / 12, or (1 + EA)^(1/12) - 1.
  def monthly_rate(yearly_percentage = yearly_rate)
    return if yearly_percentage.nil?

    yearly = BigDecimal(yearly_percentage.to_s) / PERCENT
    return yearly / MONTHS_PER_YEAR unless rate_stated_as_ea?
    return BigDecimal(0) if yearly.zero?

    BigMath.exp(BigMath.log(1 + yearly, EA_PRECISION) / MONTHS_PER_YEAR, EA_PRECISION) - 1
  end

  # The nominal yearly percentage whose twelfth is the month's rate, for math
  # that takes a yearly rate and divides it by twelve (a loan's schedule and
  # payoff). An APR is already one.
  def nominal_yearly_rate(yearly_percentage = yearly_rate)
    return yearly_percentage if yearly_percentage.nil? || !rate_stated_as_ea?

    monthly_rate(yearly_percentage) * MONTHS_PER_YEAR * PERCENT
  end

  # A month's interest on `owed` (Money or a number in the debt's currency),
  # rounded to the currency's smallest unit. Nothing owed, or a credit, owes
  # no interest. nil without a rate.
  def monthly_interest(owed, yearly_percentage = yearly_rate)
    rate = monthly_rate(yearly_percentage)
    return if rate.nil? || owed.nil?

    amount = owed.is_a?(Money) ? owed.amount : BigDecimal(owed.to_s)
    return Money.new(0, account.currency) unless amount.positive?

    Money.new((amount * rate).round(Money::Currency.new(account.currency).default_precision || 2), account.currency)
  end

  # The interest day in the month of `date`; a day past the month's end falls on its last day.
  def interest_date_in(date)
    date.change(day: [ interest_day, date.end_of_month.day ].min)
  end

  def next_interest_date(as_of: Date.current)
    return if interest_day.nil?

    this_month = interest_date_in(as_of)
    this_month >= as_of ? this_month : interest_date_in(as_of.next_month)
  end

  def refresh_interest_bill
    DebtInterest::Bill.refresh(self)
  end

  private
    # A change to how or when interest falls due starts it over from now.
    def stamp_interest_settings_saved_at
      self.interest_settings_saved_at = interest_paid ? Time.current : nil
    end

    def yearly_rate_present_for_interest
      errors.add(self.class.yearly_rate_attribute, :blank) if yearly_rate.nil?
    end
end

# A debt goal: one loan or credit card paid to zero by a target month
# (goals spec #debt-goal). Its progress is the debt's balance falling from
# what it owed the day the goal was set, which `target_amount` holds; a
# savings goal never links a debt.
module Goal::Debt
  extend ActiveSupport::Concern

  GOAL_TYPES = %w[savings debt].freeze
  DEBT_ACCOUNT_TYPES = %w[Loan CreditCard].freeze
  # Quarters of the way to zero a card marks; the fourth is the payoff itself.
  QUARTERS = 4
  DEBT_ICON = "landmark"

  included do
    belongs_to :debt_account, class_name: "Account", optional: true

    validates :goal_type, inclusion: { in: GOAL_TYPES }
    validate :debt_goal_shape, if: :debt?
    validate :started_at_locked, if: -> { debt? && persisted? && target_amount_changed? }

    before_validation :take_debt_defaults, on: :create, if: :debt?
    before_validation :normalize_target_month, if: -> { debt? && target_date_changed? }

    scope :debt, -> { where(goal_type: "debt") }
    scope :savings, -> { where(goal_type: "savings") }
  end

  def debt?
    goal_type == "debt"
  end

  def savings?
    goal_type == "savings"
  end

  # The month the debt is meant to owe nothing by.
  def target_month
    target_date&.beginning_of_month
  end

  # What the debt owed the day the goal was set.
  def debt_started_money
    Money.new(target_amount.to_d, currency)
  end

  # What the debt owes today, as its account shows it.
  def debt_owed_money
    Money.new(debt_owed, currency)
  end

  def debt_owed
    debt_account.balance.to_d
  end

  # Interest that grows the debt past where it started is no progress, never
  # negative progress.
  def debt_paid_down_money
    Money.new(debt_paid_down, currency)
  end

  def debt_paid_down
    [ target_amount.to_d - [ debt_owed, 0 ].max, 0 ].max
  end

  # Share of the way to zero, 0..1.
  def debt_progress
    return 1.to_d if debt_paid_off?
    return 0.to_d unless target_amount.to_d.positive?

    (debt_paid_down / target_amount.to_d).clamp(0, 1)
  end

  def debt_paid_off?
    debt_owed <= 0
  end

  # :paid_off, :on_track (paid off in the target month or earlier), or
  # :behind (later, or no planned payment reaches zero).
  def debt_status
    return :paid_off if debt_paid_off? || completed?
    return :behind if paid_off_in.nil? || target_month.nil?

    paid_off_in <= target_month ? :on_track : :behind
  end

  # The payoff projection (Goal::PayoffPlan) of this goal: owed, interest,
  # payments and rollover month by month to the month it reaches zero.
  def payoff_projection
    payoff_plan.projection_for(self)
  end

  # The month the projection reaches zero; nil when no planned payment
  # reaches it within the horizon.
  def paid_off_in
    payoff_projection&.paid_off_in
  end

  # Months the payoff lands before the target month; negative when after.
  # nil without a payoff month.
  def months_ahead_of_target
    return if paid_off_in.nil? || target_month.nil?

    Goal::PayoffPlan.months_between(paid_off_in, target_month)
  end

  # What trying an extra amount a month does to this debt (goals spec
  # #goals-extra); changes nothing.
  def payoff_with_extra(amount)
    payoff_plan.with_extra(self, amount)
  end

  # Whether this goal's projection left out a payment no rate converts, its
  # own or one rolled over to it; their currencies join
  # missing_exchange_rate_currencies.
  def payoff_conversion_incomplete?
    missing = payoff_projection.missing_rate_currencies
    missing_exchange_rate_currencies.merge(missing)
    missing.any?
  end

  attr_writer :payoff_plan

  def payoff_plan
    @payoff_plan ||= Goal::PayoffPlan.new(family)
  end

  # Quarters of the way to zero passed, 0..4.
  def debt_quarters_passed
    (debt_progress * QUARTERS).floor.to_i.clamp(0, QUARTERS)
  end

  # The quarter (1..3) passed since Goals last celebrated one, or nil. The
  # fourth is the payoff moment's.
  def uncelebrated_quarter
    passed = debt_quarters_passed
    passed if passed.between?(1, QUARTERS - 1) && passed > quarters_celebrated
  end

  def celebrate_quarter!
    return false unless debt?

    passed = debt_quarters_passed
    update_columns(quarters_celebrated: passed) if passed > quarters_celebrated
  end

  # A paid-off debt goal Goals has not yet celebrated (goals spec
  # #payoff-moment).
  def payoff_moment_due?
    debt? && active? && payoff_celebrated_at.nil? && debt_paid_off?
  end

  # The day the debt reached zero: the day after the last balance it owed
  # something on, or today when its history holds none.
  def debt_paid_off_on
    paid_off_on || begin
      last_owing = debt_account.balances.where(currency: debt_account.currency)
                               .where("balance > 0").maximum(:date)
      last_owing ? [ last_owing + 1, Date.current ].min : Date.current
    end
  end

  # Records the payoff moment as shown, then completes the goal, which takes
  # it out of the order. Shown once: a second call does nothing.
  def celebrate_payoff!
    return false unless payoff_moment_due?

    transaction do
      self.paid_off_on = debt_paid_off_on
      self.payoff_celebrated_at = Time.current
      self.quarters_celebrated = QUARTERS
      complete!
    end
  end

  private
    def take_debt_defaults
      return if debt_account.nil?

      self.name = debt_account.name if name.blank?
      self.icon = DEBT_ICON if icon.blank?
      self.currency = debt_account.currency
      self.target_amount = debt_owed if target_amount.blank?
    end

    def normalize_target_month
      self.target_date = target_date&.end_of_month
    end

    def debt_goal_shape
      if debt_account.nil?
        errors.add(:debt_account, :blank)
        return
      end

      errors.add(:debt_account, :must_be_debt) unless DEBT_ACCOUNT_TYPES.include?(debt_account.accountable_type)
      errors.add(:debt_account, :must_belong_to_family) unless debt_account.family_id == family_id
      errors.add(:debt_account, :must_be_visible) unless Account::VISIBLE_STATUSES.include?(debt_account.status)
      errors.add(:debt_account, :nothing_owed) if new_record? && !debt_owed.positive?
      errors.add(:debt_account, :already_has_goal) if live? && other_live_goal_on_debt?
      errors.add(:target_date, :blank) if target_date.nil?
      errors.add(:base, :debt_goal_links_no_accounts) if goal_accounts.reject(&:marked_for_destruction?).any?
      errors.add(:kind, :inclusion) unless one_off?
    end

    def started_at_locked
      errors.add(:target_amount, :locked_for_debt_goal)
    end

    def live?
      active? || paused?
    end

    def other_live_goal_on_debt?
      scope = Goal.where(debt_account_id: debt_account_id, state: %w[active paused])
      scope = scope.where.not(id: id) if persisted?
      scope.exists?
    end
end

# A goal on the Goals page (goals spec #goals-list): its progress, what is
# left, its status, and the month it finishes. In the order (`place`), it
# carries its number on the road and the buttons that move it; the top goal is
# drawn largest.
class Goals::CardComponent < ApplicationComponent
  QUARTER_MARKS = [ 25, 50, 75 ].freeze

  def initialize(goal:, place: nil, top: false, can_move_up: false, can_move_down: false, celebrating_quarter: nil, moved: false)
    @goal = goal
    @place = place
    @top = top
    @can_move_up = can_move_up
    @can_move_down = can_move_down
    @celebrating_quarter = celebrating_quarter
    @moved = moved
  end

  attr_reader :goal, :place, :celebrating_quarter

  def top? = @top
  def ordered? = !place.nil?
  def can_move_up? = @can_move_up
  def can_move_down? = @can_move_down
  def moved? = @moved

  def debt?
    goal.debt?
  end

  def progress_percent
    goal.progress_percent.to_i
  end

  # Maps goal status to a DS::ProgressRing tone, for Home's goal card.
  def self.ring_tone(goal)
    case goal.status
    when :reached, :on_track, :funded, :paid_off then :success
    else goal.needs_attention? ? :warning : :neutral
    end
  end

  def bar_tone
    goal.needs_attention? ? :warning : :success
  end

  def format_money(money)
    money.format(precision: 0)
  end

  def month_label(month)
    I18n.l(month, format: "%b %Y")
  end

  # Under the name, beside the status pill.
  def meta_line
    return debt_meta_line if debt?
    return if goal.completed? || goal.target_date.nil?

    days = (goal.target_date - Date.current).to_i
    days >= 0 ? t("goals.goal_card.days_left", count: days) : t("goals.goal_card.past_due")
  end

  # The month the goal finishes, at the card's right: [label, month, late?].
  def finish
    if debt?
      return if goal.debt_status == :paid_off || goal.paid_off_in.nil?

      [ t("goals.goal_card.paid_off_in"), month_label(goal.paid_off_in), goal.debt_status == :behind ]
    elsif (month = goal.reached_in)
      [ t("goals.goal_card.reached_in"), month_label(month), goal.target_date.present? && month > goal.target_date ]
    end
  end

  # A debt goal no planned payment pays off, still owing.
  def no_payment_plan?
    debt? && goal.debt_status == :behind && goal.paid_off_in.nil?
  end

  def quarter_passed?(mark)
    goal.debt_progress * 100 >= mark
  end

  def celebrating_mark
    QUARTER_MARKS[celebrating_quarter - 1] if celebrating_quarter
  end

  def celebration_label
    t("goals.goal_card.quarter_reached.q#{celebrating_quarter}", zero: format_money(Money.new(0, goal.currency)))
  end

  def progress_label
    key = debt? ? "aria_paid_down" : "aria_saved"
    t("goals.goal_card.#{key}", percent: progress_percent)
  end

  # Single screen-reader sentence for the card's whole-card link.
  def aria_label
    [ goal.name, Goals::StatusPillComponent.new(goal: goal).label, progress_label ].join(", ")
  end

  def avatar_size
    top? ? "xl" : "lg"
  end

  private
    def debt_meta_line
      if goal.debt_status == :paid_off
        day = goal.paid_off_on || goal.debt_paid_off_on
        return t("goals.goal_card.paid_off_on", date: I18n.l(day, format: :long))
      end
      target = month_label(goal.target_month)
      return t("goals.goal_card.no_payment_plan", target: target) if goal.paid_off_in.nil?

      ahead = goal.months_ahead_of_target
      if ahead.negative?
        t("goals.goal_card.months_after_target", count: -ahead, target: target)
      elsif ahead.positive?
        t("goals.goal_card.target_months_ahead", count: ahead, target: target)
      else
        t("goals.goal_card.target", target: target)
      end
    end
end

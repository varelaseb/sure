# The payoff moment (goals spec #payoff-moment): a debt goal just paid off,
# celebrated full screen on Goals until the owner moves on. Draws a
# Goal::PayoffMoment; the goal-payoff-moment controller runs its motion and
# records it as shown.
class Goals::PayoffMomentComponent < ApplicationComponent
  # The confetti's colors, from the goal palette.
  CONFETTI_COLORS = Goal::COLORS.values_at(0, 1, 2, 4, 7, 8).freeze
  # Steps a counting figure passes through on its way to the end.
  REEL_STEPS = 4

  def initialize(moment:)
    @moment = moment
  end

  attr_reader :moment

  delegate :goal, :unlock, to: :moment

  def money(value)
    value.format(precision: 0)
  end

  def month(date)
    I18n.l(date, format: "%B %Y")
  end

  def zero_money
    Money.new(0, goal.currency)
  end

  # From what the debt started at down to zero.
  def zero_reel_values
    reel_values(moment.started_money, zero_money)
  end

  # From the next goal's own payment up to it plus what rolls over.
  def payment_reel_values
    reel_values(unlock.own, unlock.payment)
  end

  def count_reel_values
    [ moment.cleared_count - 1, moment.cleared_count ].map(&:to_s)
  end

  def took_label
    t("goals.payoff_moment.took_months", count: moment.months_taken)
  end

  def rung_detail(rung)
    if rung.paid?
      t("goals.payoff_moment.rung_paid_off", month: month(rung.paid_off_on))
    elsif rung.paid_off_in
      t("goals.payoff_moment.rung_paid_off_in", month: month(rung.paid_off_in))
    else
      t("goals.payoff_moment.rung_no_plan")
    end
  end

  def show_was?
    unlock.was && unlock.now && unlock.was != unlock.now
  end

  def months_sooner
    sooner = unlock.months_sooner
    sooner if sooner&.positive?
  end

  # A column of values the figure scrolls through; it rests on the last.
  def reel(values, target:, box_class: "h-[1em] leading-none", item_class: "h-[1em] leading-none", align: "items-start")
    last = values.size - 1
    tag.span(class: "inline-block overflow-hidden align-[-0.14em] #{box_class}", aria: { hidden: true }) do
      tag.span(class: "flex flex-col #{align}",
               style: "transform: translateY(-#{last * 100 / values.size.to_f}%)",
               data: { goal_payoff_moment_target: target }) do
        safe_join(values.map { |value| tag.span(value, class: "block whitespace-nowrap #{item_class}") })
      end
    end
  end

  private
    def reel_values(from, to)
      return [ money(to) ] if from == to

      (0..REEL_STEPS).map do |step|
        money(Money.new(from.amount + (to.amount - from.amount) * step / REEL_STEPS, to.currency))
      end
    end
end

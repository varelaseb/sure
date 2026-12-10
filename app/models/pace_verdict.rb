# A change in a budget's pace verdict, or a budget line's when category is
# set (docs/specs/spending-pace.spec.html#pace-record). The assistant reads
# these through Assistant::Function::GetSpendingPace.
class PaceVerdict < ApplicationRecord
  include Monetizable

  belongs_to :family
  belongs_to :budget
  belongs_to :category, optional: true

  validates :verdict, inclusion: { in: Budget::Pace::VERDICTS }

  monetize :behind

  scope :for_month, -> { where(category_id: nil) }

  class << self
    # Writes a record when `pace`'s verdict differs from the last one kept
    # for this budget, or this line of it.
    def record!(budget:, pace:, category: nil)
      last = where(budget: budget, category: category).order(:created_at).last
      return last if last&.verdict == pace.verdict

      create!(
        family_id: budget.family_id, budget: budget, category: category,
        week_start_date: pace.this_week.start_date, verdict: pace.verdict,
        behind: pace.behind, weeks_behind: pace.weeks_behind, currency: budget.currency
      )
    end
  end
end

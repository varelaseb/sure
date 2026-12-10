require "test_helper"

class RecordPaceVerdictsJobTest < ActiveJob::TestCase
  test "records each current budget's verdict once, and again only when it changes" do
    budget = budgets(:one)
    PaceVerdict.delete_all

    RecordPaceVerdictsJob.perform_now
    month = budget.pace_verdicts.for_month
    assert_equal 1, month.count
    assert_equal Budget.find(budget.id).pace.verdict, month.sole.verdict

    RecordPaceVerdictsJob.perform_now
    assert_equal 1, budget.pace_verdicts.for_month.count
  end

  test "skips budgets with nothing budgeted" do
    budgets(:one).update!(budgeted_spending: 0)
    PaceVerdict.delete_all

    RecordPaceVerdictsJob.perform_now

    assert_equal 0, PaceVerdict.count
  end
end

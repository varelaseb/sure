require "test_helper"

class DraftBudgetProposalsJobTest < ActiveJob::TestCase
  test "each family gets its due proposal drafted, and one family's failure holds back no other" do
    families = Family.all.to_a
    BudgetProposal.expects(:draft_due!).with(families.first).raises(StandardError, "bad data")
    families.drop(1).each { |family| BudgetProposal.expects(:draft_due!).with(family) }

    DraftBudgetProposalsJob.perform_now
  end
end

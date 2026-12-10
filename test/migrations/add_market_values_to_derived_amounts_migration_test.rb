# frozen_string_literal: true

require "test_helper"
require Rails.root.join("db/migrate/20261210200003_add_market_values_to_derived_amounts")

# docs/specs/currency-conversion.spec.html#where-on-deploy
class AddMarketValuesToDerivedAmountsMigrationTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  test "the migration schedules the reserve target refresh that fills each market target" do
    assert_enqueued_with(job: RefreshMaintainedGoalTargetsJob) do
      ActiveRecord::Migration.suppress_messages { AddMarketValuesToDerivedAmounts.new.up }
    end
  end
end

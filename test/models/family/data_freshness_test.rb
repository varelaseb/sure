require "test_helper"

class Family::DataFreshnessTest < ActiveSupport::TestCase
  setup do
    @family = families(:dylan_family)
    @memory_store = ActiveSupport::Cache::MemoryStore.new
    Rails.stubs(:cache).returns(@memory_store)
  end

  test "caches provider and import sources across reads, skipping provider table scans" do
    first_queries = record_sql { Family::DataFreshness.new(@family).sources }
    assert_operator first_queries.count { |sql| sql.include?("_items") }, :>=, 10

    second_queries = record_sql { Family::DataFreshness.new(@family).sources }
    assert_equal 0, second_queries.count { |sql| sql.include?("_items") }
  end

  test "invalidates immediately when a sync completes" do
    Sync.where(syncable_type: Provider::Factory.connection_declarations.map { |p| p[:type] }).delete_all
    connection = ProviderConnectionStatus.for_family(@family).reject { |c| c[:scheduled_for_deletion] }.first
    assert connection, "expected fixture provider connection"

    old_time = 5.days.ago.change(usec: 0)
    Sync.create!(syncable_type: connection[:provider_type], syncable_id: connection[:id], status: "completed", completed_at: old_time, created_at: old_time)

    assert_equal 1, Family::DataFreshness.new(@family).stale_sources.size

    fresh_time = 10.minutes.ago.change(usec: 0)
    Sync.create!(syncable_type: connection[:provider_type], syncable_id: connection[:id], status: "completed", completed_at: fresh_time, created_at: fresh_time)

    freshness = Family::DataFreshness.new(@family)
    assert_empty freshness.stale_sources
    assert_in_delta fresh_time.to_f, freshness.oldest.updated_at.to_f, 1.0
  end

  test "invalidates immediately when a manual account import completes" do
    account = @family.accounts.create!(name: "Freshness Bank", balance: 0, currency: "USD", accountable: Depository.new)
    assert_nil Family::DataFreshness.new(@family).sources.find { |s| s.name == "Freshness Bank" }

    import = @family.imports.create!(type: "TransactionImport", account: account, status: "complete")
    import.update_columns(updated_at: 4.days.ago)

    source = Family::DataFreshness.new(@family).sources.find { |s| s.name == "Freshness Bank" }
    assert source
    assert_equal 4, source.days_old
  end

  test "staleness stays accurate as time passes on cached timestamps" do
    account = @family.accounts.create!(name: "Clock Bank", balance: 0, currency: "USD", accountable: Depository.new)
    @family.imports.create!(type: "TransactionImport", account: account, status: "complete")

    assert_nil Family::DataFreshness.new(@family).stale_sources.find { |s| s.name == "Clock Bank" }

    travel 4.days do
      stale = Family::DataFreshness.new(@family).stale_sources.find { |s| s.name == "Clock Bank" }
      assert stale
      assert_equal 4, stale.days_old
    end
  end

  private
    def record_sql(&block)
      sqls = []
      ActiveSupport::Notifications.subscribed(->(*, payload) { sqls << payload[:sql] unless payload[:cached] }, "sql.active_record", &block)
      sqls
    end
end

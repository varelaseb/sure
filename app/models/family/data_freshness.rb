# How fresh the family's data is (docs/specs/home.spec.html#card-fresh): when
# each source last brought data in. A source is each bank connection, and for
# accounts filled by import, their latest import (#cards-source).
class Family::DataFreshness
  STALE_AFTER = 3.days

  Source = Data.define(:name, :updated_at) do
    def days_old
      (Date.current - updated_at.to_date).to_i
    end
  end

  attr_reader :family

  def initialize(family)
    @family = family
  end

  CACHE_TTL = 10.minutes

  # Oldest first.
  def sources
    @sources ||= begin
      raw = Rails.cache.fetch(cache_key, expires_in: CACHE_TTL) do
        (connection_sources + import_sources).sort_by(&:updated_at).map { |s| [ s.name, s.updated_at ] }
      end
      raw.map { |name, updated_at| Source.new(name: name, updated_at: updated_at) }
    end
  end

  def oldest
    sources.first
  end

  def stale_sources
    sources.select { |source| source.updated_at < STALE_AFTER.ago }
  end

  private
    def cache_key
      sync_completed_at, sync_activity_at = Family.where(id: family.id)
        .pick(:latest_sync_completed_at, :latest_sync_activity_at)
      imports_count, imports_max = family.imports.complete
        .pick(Arel.sql("count(*)"), Arel.sql('max("imports"."updated_at")'))

      [
        "family_data_freshness/v1",
        family.id,
        sync_completed_at&.to_f,
        sync_activity_at&.to_f,
        "imp:#{imports_count}-#{imports_max&.to_f}",
        family.accounts_status_version
      ].join("/")
    end

    def connection_sources
      ProviderConnectionStatus.for_family(family).filter_map do |connection|
        next if connection[:scheduled_for_deletion]

        synced_at = connection.dig(:sync, :last_synced_at)
        Source.new(name: connection.dig(:institution, :name), updated_at: synced_at) if synced_at
      end
    end

    # Accounts with no bank connection, by their latest completed import.
    def import_sources
      accounts = family.accounts.visible.manual
      latest = family.imports.complete.where(account_id: accounts.select(:id)).group(:account_id).maximum(:updated_at)
      names = family.accounts.where(id: latest.keys).pluck(:id, :name).to_h

      latest.map { |account_id, updated_at| Source.new(name: names.fetch(account_id), updated_at: updated_at) }
    end
end

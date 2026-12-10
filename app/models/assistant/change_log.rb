# Writes one server log line for each thing an assistant tool call changes
# (spec assistant #changes-what): its name, when, each value before and after,
# and the chat and message that asked. Every model save and destroy inside the
# call reports here (Assistant::ChangeLog::Tracked), so a writing tool needs no
# code of its own, and a read-only tool writes no line. A write that skips
# model callbacks (update_all, delete_all, insert_all) is not seen. Nothing
# reads the line back (#changes-unseen).
class Assistant::ChangeLog
  LOG_TAG = "[assistant_change]"

  # Derived state, caches and usage records the app writes on its own, a read
  # tool's included (a fetched exchange rate, a model call's usage), not a
  # change anyone asked for.
  UNLOGGED_MODELS = %w[
    Sync Balance DebugLogEntry ExchangeRate ExchangeRatePair Security::Price LlmUsage PageCacheEntry
  ].freeze
  UNLOGGED_ATTRIBUTES = %w[created_at updated_at].freeze

  # A part's changes go on the line of the thing it is part of: a transaction,
  # valuation or trade on its entry's, a tag on its transaction's.
  OWNERS = { "Transaction" => :entry, "Valuation" => :entry, "Trade" => :entry, "Tagging" => :taggable }.freeze

  Event = Struct.new(:record, :subject, :created, :destroyed, :changes, :discarded, keyword_init: true)

  # A thing the log names that is not a record of its own, as a memory document.
  Subject = Data.define(:type, :id, :name)

  class << self
    # Runs the block as one tool call of the chat message that asked for it,
    # then logs what the call changed. A raise still logs what it committed.
    def record(message:, tool:)
      log = new(message: message, tool: tool)
      outer = current
      self.current = log
      yield
    ensure
      self.current = outer
      log&.write
    end

    def current
      ActiveSupport::IsolatedExecutionState[:assistant_change_log]
    end

    private
      def current=(log)
        ActiveSupport::IsolatedExecutionState[:assistant_change_log] = log
      end
  end

  def initialize(message:, tool:)
    @message = message
    @tool = tool
    @events = []
  end

  def track(record, destroyed: false)
    return if record.class.name.in?(UNLOGGED_MODELS)

    changes =
      if destroyed
        record.attributes.transform_values { |before| [ before, nil ] }
      else
        record.saved_changes.transform_values(&:dup)
      end
    changes.except!(*UNLOGGED_ATTRIBUTES)
    memory = destroyed ? [] : memory_events(record, changes)

    events = memory
    unless changes.empty?
      # A removed part's owner is read now, while it can still be found; a new
      # part's at write time, once its owner is saved too.
      events += [ Event.new(
        record: record,
        subject: (subject_of(record) if destroyed),
        created: !destroyed && record.previously_new_record?,
        destroyed: destroyed,
        changes: changes
      ) ]
    end
    return if events.empty?

    @events.concat(events)

    # A change rolled back inside the call never happened.
    transaction = record.class.current_transaction
    transaction.after_rollback { events.each { |event| event.discarded = true } } if transaction.open?
  end

  def write
    lines.each { |line| Rails.logger.info("#{LOG_TAG} #{line.to_json}") }
  end

  def lines
    events = @events.reject(&:discarded)
    events.each { |event| event.subject ||= subject_of(event.record) }
    events.group_by { |event| key(event.subject) }.filter_map do |_, subject_events|
      line_for(subject_events.last.subject, subject_events)
    end
  end

  private
    attr_reader :message, :tool

    def subject_of(record)
      owner = OWNERS[record.class.name]
      parent = owner && record.public_send(owner)
      parent ? subject_of(parent) : record
    end

    def key(record)
      return [ record.type, record.id, record.name ] if record.is_a?(Subject)

      [ record.class.base_class.name, record.id ]
    end

    # A user's memory documents ride in their preferences beside keys the
    # assistant does not own: each changed document is a line of its own,
    # named Memory, and of the rest only the keys that changed stay, each as
    # "preferences.<key>".
    def memory_events(record, changes)
      return [] unless record.is_a?(User) && changes.key?("preferences")

      before, after = changes.delete("preferences").map { |prefs| prefs.to_h }
      (before.keys | after.keys).excluding(Assistant::Memory::PREFERENCES_KEY).each do |preference|
        changes["preferences.#{preference}"] = [ before[preference], after[preference] ] unless before[preference] == after[preference]
      end

      Assistant::Memory::DOCUMENTS.filter_map do |document|
        was, now = [ before, after ].map { |prefs| prefs.dig(Assistant::Memory::PREFERENCES_KEY, document).to_s }
        next if was == now

        subject = Subject.new(type: "Memory", id: record.id, name: document.titleize)
        Event.new(record: subject, subject: subject, created: false, destroyed: false, changes: { "text" => [ was, now ] })
      end
    end

    # Created or removed only when the thing itself was, not a part of it. A
    # removed thing's line holds its own values; its parts went with it.
    def line_for(subject, events)
      own = events.select { |event| key(event.record) == key(subject) }
      created = own.any?(&:created)
      removed = own.any?(&:destroyed)
      return if created && removed

      values = merged_changes(removed ? own : events, subject)
      values.reject! { |_, (before, after)| before == after } unless created || removed
      return if values.empty?

      {
        at: Time.current.iso8601(3),
        tool: tool,
        change: created ? "created" : (removed ? "removed" : "updated"),
        type: subject.is_a?(Subject) ? subject.type : subject.class.name,
        id: subject.id,
        name: name_of(subject),
        values: filter(values.transform_values { |(before, after)| shown(before, after, created:, removed:) }),
        chat_id: message&.chat_id,
        message_id: message&.id
      }
    end

    # The earliest before and the latest after of each value the call touched,
    # a part's named by its model, as "transaction.category_id".
    def merged_changes(events, subject)
      events.each_with_object({}) do |event, merged|
        part = key(event.record) != key(subject)
        event.changes.each do |attribute, (before, after)|
          next if part && attribute == "id"

          name = part ? "#{event.record.model_name.element}.#{attribute}" : attribute
          merged[name] = [ merged.key?(name) ? merged[name].first : before, after ]
        end
      end
    end

    # A created thing has no before and a removed one no after.
    def shown(before, after, created:, removed:)
      return { after: after } if created
      return { before: before } if removed

      { before: before, after: after }
    end

    def name_of(subject)
      %i[name_with_parent name display_name title].each do |method|
        value = subject.try(method)
        return value.to_s if value.present?
      end
      nil
    end

    def filter(values)
      ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters).filter(values)
    end
end

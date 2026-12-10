# Writes one server log line for each thing an assistant tool call changes
# (spec assistant #changes-what): its name, when, each value before and after,
# and the chat and message that asked. Every model save and destroy inside the
# call reports here (Assistant::ChangeLog::Tracked), so a writing tool needs no
# code of its own, and a read-only tool writes no line. A write that skips
# model callbacks (update_all, delete_all, insert_all) is not seen. Nothing
# reads the line back (#changes-unseen).
class Assistant::ChangeLog
  LOG_TAG = "[assistant_change]"

  # Derived state the app rewrites after a change, not a change anyone asked for.
  UNLOGGED_MODELS = %w[Sync Balance DebugLogEntry].freeze
  UNLOGGED_ATTRIBUTES = %w[created_at updated_at].freeze

  # A part's changes go on the line of the thing it is part of: a transaction,
  # valuation or trade on its entry's, a tag on its transaction's.
  OWNERS = { "Transaction" => :entry, "Valuation" => :entry, "Trade" => :entry, "Tagging" => :taggable }.freeze

  Event = Struct.new(:record, :subject, :created, :destroyed, :changes, :discarded, keyword_init: true)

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
    return if changes.empty?

    # A removed part's owner is read now, while it can still be found; a new
    # part's at write time, once its owner is saved too.
    event = Event.new(
      record: record,
      subject: (subject_of(record) if destroyed),
      created: !destroyed && record.previously_new_record?,
      destroyed: destroyed,
      changes: changes
    )
    @events << event

    # A change rolled back inside the call never happened.
    transaction = record.class.current_transaction
    transaction.after_rollback { event.discarded = true } if transaction.open?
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
      [ record.class.base_class.name, record.id ]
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
        type: subject.class.name,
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

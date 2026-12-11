class Chat < ApplicationRecord
  include Debuggable

  SteerIntake = Data.define(:taken_messages, :assistant_message, :split, :finished)

  RATE_LIMIT_PATTERNS = [
    /\b429\b/i,
    /rate limit/i,
    /too many requests/i,
    /quota exceeded/i
  ].freeze

  TEMPORARY_PROVIDER_PATTERNS = [
    /\b5\d\d\b/i,
    /service unavailable/i,
    /temporarily unavailable/i,
    /gateway timeout/i,
    /bad gateway/i,
    /overloaded/i,
    /time(?:out|d?\s*out)/i,
    /connection reset/i
  ].freeze

  AUTH_CONFIGURATION_PATTERNS = [
    /unauthorized/i,
    /authentication/i,
    /invalid api key/i,
    /incorrect api key/i,
    /access token/i
  ].freeze

  belongs_to :user

  has_one :viewer, class_name: "User", foreign_key: :last_viewed_chat_id, dependent: :nullify # "Last chat user has viewed"
  has_many :messages, dependent: :destroy

  validates :title, presence: true

  scope :ordered, -> { order(created_at: :desc) }

  class << self
    def start!(prompt, model:)
      # Ensure we have a valid model by using the default if none provided
      effective_model = model.presence || default_model

      create!(
        title: generate_title(prompt),
        messages: [ UserMessage.new(content: prompt, ai_model: effective_model) ]
      )
    end

    def generate_title(prompt)
      prompt.first(80)
    end

    # Returns the default AI model to use for chats.
    # Resolved from the configured llm_provider so installs that swap providers
    # don't have to manually update every chat default. Falls through to a
    # provider that actually has credentials configured, otherwise the chosen
    # provider's classes would later raise "no LLM provider supports model …"
    # even when the other provider is configured.
    def default_model
      prefers_anthropic = Setting.llm_provider == "anthropic"

      if prefers_anthropic && Provider::Anthropic.configured?
        Provider::Anthropic.effective_model.presence || Setting.anthropic_model
      elsif Provider::Openai.configured?
        Provider::Openai.effective_model.presence || Setting.openai_model
      elsif Provider::Anthropic.configured?
        Provider::Anthropic.effective_model.presence || Setting.anthropic_model
      else
        Provider::Openai.effective_model.presence || Setting.openai_model
      end
    end
  end

  def needs_assistant_response?
    last_message = thread_messages.last
    last_message.present? && (last_message.role != "assistant" || last_message.failed?)
  end

  def retry_last_message!
    update!(error: nil)
    return if in_progress_assistant_message.present?
    return unless needs_assistant_response?

    last_user_message = messages.where(type: "UserMessage", status: "complete").ordered.last
    ask_assistant_later(last_user_message) if last_user_message.present?
  end

  def update_latest_response!(provider_response_id)
    update!(latest_assistant_response_id: provider_response_id)
  end

  def add_error(e)
    update!(error: build_error_payload(e).to_json)
    broadcast_append target: messages_target, partial: "chats/error", locals: { chat: self }
  end

  def presentable_error_message
    return nil if error.blank?
    parsed_error_payload["message"].presence || classify_error_message(error)
  end

  def technical_error_message
    parsed_error_payload["technical_message"].presence || parsed_legacy_error_message || error
  end

  def clear_error
    update! error: nil
    broadcast_remove target: error_target
  end

  def conversation_messages
    messages.where(type: [ "UserMessage", "AssistantMessage" ])
  end

  def in_progress_assistant_message
    messages.where(type: "AssistantMessage", status: "pending").ordered.last
  end

  def queued_steering_messages
    messages.where(type: "UserMessage", status: "pending").order(created_at: :asc, id: :asc)
  end

  def thread_messages
    conversation_messages.where.not(type: "UserMessage", status: "pending").ordered
  end

  def messages_target
    ActionView::RecordIdentifier.dom_id(self, :messages)
  end

  def steer_queue_target
    ActionView::RecordIdentifier.dom_id(self, :steer_queue_region)
  end

  def error_target
    ActionView::RecordIdentifier.dom_id(self, :chat_error)
  end

  def broadcast_steer_queue(queued_messages = queued_steering_messages.to_a)
    broadcast_replace target: steer_queue_target,
      partial: "chats/steer_queue",
      locals: { chat: self, queued_messages: queued_messages }
  end

  # Atomically posts a user message on this chat: queues it as pending when an assistant
  # reply is already in progress, otherwise saves it complete and starts a new reply.
  def post_user_message(content:, ai_model: nil)
    effective_model = ai_model.presence || self.class.default_model

    with_lock do
      if in_progress_assistant_message.present?
        message = UserMessage.new(chat: self, content: content, ai_model: effective_model, status: :pending)
        message.save
        message
      else
        message = UserMessage.new(chat: self, content: content, ai_model: effective_model, status: :complete, skip_auto_ask: true)
        ask_assistant_later(message) if message.save
        message
      end
    end
  end

  def post_user_message!(content:, ai_model: nil)
    effective_model = ai_model.presence || self.class.default_model

    with_lock do
      if in_progress_assistant_message.present?
        UserMessage.create!(chat: self, content: content, ai_model: effective_model, status: :pending)
      else
        message = UserMessage.create!(chat: self, content: content, ai_model: effective_model, status: :complete, skip_auto_ask: true)
        ask_assistant_later(message)
        message
      end
    end
  end

  # Atomically takes in waiting pending UserMessages at the next step of a running reply.
  # When finish_if_empty is true and no messages wait, finishes assistant_message inside
  # the same lock so a concurrent post_user_message cannot race past finish!.
  # Returns nil if a persisted assistant_message is no longer pending (e.g. cleared/failed by watchdog).
  def take_steering_messages!(assistant_message, model: self.class.default_model, finish_if_empty: false)
    unless assistant_message&.persisted?
      promoted = promote_queued_steering_messages!
      return SteerIntake.new(taken_messages: promoted, assistant_message: assistant_message, split: false, finished: false)
    end

    result = nil
    had_words = false
    next_assistant = nil

    begin
      with_lock do
        current = messages.find_by(id: assistant_message.id)
        next unless current&.is_a?(AssistantMessage) && current.pending?

        pending_users = queued_steering_messages.to_a

        if pending_users.empty?
          if finish_if_empty
            assistant_message.reload
            assistant_message.skip_broadcast = true
            assistant_message.update!(status: :complete, progress: nil)
            result = SteerIntake.new(taken_messages: [], assistant_message: assistant_message, split: false, finished: true)
          else
            result = SteerIntake.new(taken_messages: [], assistant_message: assistant_message, split: false, finished: false)
          end
          next
        end

        assistant_message.reload
        had_words = assistant_message.content.present?

        if had_words
          assistant_message.skip_broadcast = true
          assistant_message.update!(status: :complete, progress: nil)

          floor_ts = [ Time.current, assistant_message.created_at ].max
          last_user_ts = promote_user_messages_in_lock(pending_users, starting_after: floor_ts)

          next_ts = last_user_ts + 0.001
          next_assistant = messages.create!(
            type: "AssistantMessage",
            content: "",
            ai_model: model,
            status: :pending,
            progress: I18n.t("chats.thinking"),
            created_at: next_ts,
            updated_at: next_ts + 0.001,
            skip_broadcast: true
          )

          result = SteerIntake.new(
            taken_messages: pending_users,
            assistant_message: next_assistant,
            split: true,
            finished: false
          )
        else
          latest_thread_ts = thread_messages.where.not(id: assistant_message.id).maximum(:created_at)
          floor_ts = [ latest_thread_ts, pending_users.first.created_at - 0.001 ].compact.max
          last_user_ts = promote_user_messages_in_lock(pending_users, starting_after: floor_ts)

          moved_ts = [ Time.current, last_user_ts + 0.001 ].max
          moved_updated_at = moved_ts + 0.001
          AssistantMessage.where(id: assistant_message.id, status: :pending)
                          .update_all(created_at: moved_ts, updated_at: moved_updated_at)
          sync_message_attributes(assistant_message, created_at: moved_ts, updated_at: moved_updated_at)

          result = SteerIntake.new(
            taken_messages: pending_users,
            assistant_message: assistant_message,
            split: false,
            finished: false
          )
        end
      end
    ensure
      assistant_message.skip_broadcast = false if assistant_message
      next_assistant.skip_broadcast = false if next_assistant
    end

    return nil unless result

    if result.finished
      assistant_message.broadcast_update_to(self)
    elsif result.taken_messages.any?
      if had_words
        assistant_message.broadcast_update_to(self)
        result.taken_messages.each { |user_message| user_message.broadcast_append_to(self, target: messages_target) }
        result.assistant_message.broadcast_append_to(self, target: messages_target)
      else
        assistant_message.broadcast_remove_to(self)
        result.taken_messages.each { |user_message| user_message.broadcast_append_to(self, target: messages_target) }
        assistant_message.broadcast_append_to(self, target: messages_target)
      end
      broadcast_steer_queue
    end

    result
  end

  # Promotes waiting pending UserMessages into the thread on failure so Retry answers from them.
  def promote_queued_steering_messages!
    promoted = []

    with_lock do
      pending_users = queued_steering_messages.to_a
      next if pending_users.empty?

      latest_thread_ts = thread_messages.maximum(:created_at)
      floor_ts = [ Time.current, latest_thread_ts ].compact.max
      promote_user_messages_in_lock(pending_users, starting_after: floor_ts)
      promoted = pending_users
    end

    return promoted if promoted.empty?

    promoted.each { |user_message| user_message.broadcast_append_to(self, target: messages_target) }
    broadcast_steer_queue
    promoted
  end

  def ask_assistant_later(message)
    clear_error
    pending_at = message&.created_at ? [ Time.current, message.created_at + 0.001 ].max : Time.current
    pending = messages.create!(
      type: "AssistantMessage",
      content: "",
      ai_model: self.class.default_model,
      status: :pending,
      created_at: pending_at,
      updated_at: pending_at
    )
    AssistantResponseJob.perform_later(message, pending)
    pending
  end

  def ask_assistant(message, assistant_message: nil)
    # The assistant can be turned off while a response is still queued. Drop
    # the pending "Thinking…" bubble rather than calling a provider.
    unless user.family.assistant_enabled?
      assistant_message&.destroy
      promote_queued_steering_messages!
      return
    end

    if assistant_message
      broadcast_pending_status(assistant_message)
      assistant_message.started!
    end
    assistant.respond_to(message, assistant_message: assistant_message)
  end

  # What a pending bubble says: whether other interactive requests are ahead of the reply at its
  # local model host, else the reply's persisted progress step if any, else Thinking.
  def pending_status(assistant_message)
    gate = model_gate
    in_line = gate && (assistant_message.started? ? gate.behind_interactive?(assistant_message.gate_id) : gate.interactive?)
    return I18n.t("chats.waiting_in_line") if in_line

    assistant_message.progress.presence || I18n.t("chats.thinking")
  end

  def broadcast_pending_status(assistant_message, status = pending_status(assistant_message))
    broadcast_update target: ActionView::RecordIdentifier.dom_id(assistant_message, :status), html: ERB::Util.html_escape(status)
  end

  # The id its tools' AI requests carry (Ai::CallContext.job).
  def correlation_id = "chat:#{id}"

  # How long a pending "Thinking…" bubble may wait before the browser watchdog
  # reports it as undelivered. Configurable because a local model on slow
  # hardware can legitimately take minutes to produce its first token, and the
  # custom OpenAI-compatible provider path is non-streaming — so nothing renders
  # until the whole generation finishes.
  DEFAULT_RESPONSE_TIMEOUT = 90.seconds

  # Floor on the configured value. Below this the watchdog would fire during
  # normal cloud-model latency and kill healthy responses.
  MIN_RESPONSE_TIMEOUT = 30.seconds

  # How far *below* the client timeout the server's own floor sits, so a client
  # whose clock runs modestly ahead is not refused on its first report. This is
  # only an optimisation to keep retries rare: correctness for arbitrary skew
  # comes from `MessagesController#report_timeout` answering non-OK when it
  # declines, which leaves the watchdog free to try again on its next tick.
  SERVER_TIMEOUT_GRACE = 10.seconds

  class << self
    # Client-side watchdog timeout. Precedence: ENV > Setting > default, with
    # non-positive values treated as unset (a 0-second timeout is never meant).
    def response_timeout
      configured = ENV["AI_RESPONSE_TIMEOUT"].to_s.strip.to_i
      configured = Setting.ai_response_timeout.to_i unless configured.positive?
      return DEFAULT_RESPONSE_TIMEOUT unless configured.positive?

      [ configured.seconds, MIN_RESPONSE_TIMEOUT ].max
    end

    # Same value in milliseconds, for the Stimulus `responseTimeout` value.
    def response_timeout_ms
      response_timeout.to_i * 1000
    end

    # Minimum age before the server will treat a still-pending response as
    # undelivered. The client clock is untrusted, so the server enforces its own
    # floor — kept just under the client's so a genuine report is never refused.
    def undelivered_response_timeout
      response_timeout - SERVER_TIMEOUT_GRACE
    end
  end

  # Handles the case where an assistant response was never delivered — the
  # background worker never ran `AssistantResponseJob` (or it died before it
  # could broadcast an error), leaving a `pending` "Thinking…" bubble forever.
  # Mirrors `Assistant::Builtin`'s rescue: clears the dead bubble, records a
  # friendly error + a debug log entry, and broadcasts the error/Retry UI.
  #
  # Driven by an untrusted client watchdog, so the state change is gated behind a
  # row lock + a server-side age check: we re-read the row under lock and only act
  # if it is *still* pending and has genuinely waited past the timeout, so we never
  # race a worker that is finishing a legitimate (slow) response. A reply still in
  # line isn't undelivered: its bubble says so, and the watchdog asks again.
  def handle_undelivered_response!(assistant_message)
    return false unless assistant_message.is_a?(AssistantMessage)

    if assistant_message.pending? && in_line?(assistant_message)
      broadcast_pending_status(assistant_message, I18n.t("chats.waiting_in_line"))
      return false
    end

    resolved = assistant_message.with_lock do
      next false unless assistant_message.pending?
      next false if assistant_message.updated_at > self.class.undelivered_response_timeout.ago

      if assistant_message.content.blank?
        assistant_message.destroy!
      else
        # Demote partially-streamed turns to `failed` and clear progress so history
        # builders exclude them and open clients drop the status line.
        assistant_message.update!(status: :failed, progress: nil)
      end
      true
    end

    return false unless resolved

    promote_queued_steering_messages!
    capture_undelivered_response!(assistant_message)
    update!(error: undelivered_error_payload(assistant_message).to_json)
    broadcast_append target: messages_target, partial: "chats/error", locals: { chat: self }
    true
  end

  private

    def promote_user_messages_in_lock(user_messages, starting_after:)
      cursor = starting_after
      user_messages.each do |user_message|
        cursor += 0.001
        UserMessage.where(id: user_message.id, status: :pending)
                   .update_all(status: "complete", created_at: cursor, updated_at: cursor)
        sync_message_attributes(user_message, status: "complete", created_at: cursor, updated_at: cursor)
      end
      cursor
    end

    def sync_message_attributes(message, **attrs)
      attrs.each { |key, value| message.write_attribute(key, value) }
      message.clear_attribute_changes(attrs.keys.map(&:to_s))
    end

    def model_gate = BackgroundJobHealth.model_gate(Ai::Sequencer.chat_endpoint(user))

    # Its job is queued, or its request waits for a place at its local model host's gate.
    def in_line?(assistant_message)
      return BackgroundJobHealth.reply_queued?(assistant_message) unless assistant_message.started?

      model_gate&.waiting?(assistant_message.gate_id) || false
    end

    # A reply whose job started took too long; one whose job never did was lost, or no worker runs it.
    def undelivered_error_payload(assistant_message)
      reason = if assistant_message.started?
        "AssistantResponseJob started and didn't answer within #{self.class.response_timeout.inspect}"
      else
        "The background worker did not process AssistantResponseJob"
      end

      {
        message: I18n.t(assistant_message.started? ? "chat.errors.timed_out" : "chat.errors.no_response"),
        technical_message: "Assistant response was never delivered. #{reason} " \
          "for message ##{assistant_message.id} (model #{assistant_message.ai_model}). #{BackgroundJobHealth.summary}",
        type: "DeliveryTimeout"
      }
    end

    def capture_undelivered_response!(assistant_message)
      DebugLogEntry.capture(
        category: "assistant",
        level: "error",
        message: assistant_message.started? ? "Assistant response not delivered in time" : "Assistant response not delivered — background worker likely down or not polling the AI queues",
        source: "chat.delivery_timeout",
        metadata: {
          chat_id: id,
          message_id: assistant_message.id,
          ai_model: assistant_message.ai_model,
          waited_seconds: (Time.current - assistant_message.created_at).round,
          background_jobs: BackgroundJobHealth.snapshot
        },
        family: user&.family
      )
    end

    def build_error_payload(error)
      technical_message = error_message_for(error)

      {
        message: classify_error_message(technical_message),
        technical_message: technical_message,
        type: error.class.name
      }
    end

    def classify_error_message(message)
      normalized_message = message.to_s.strip
      return I18n.t("chat.errors.default") if normalized_message.blank?

      if RATE_LIMIT_PATTERNS.any? { |pattern| normalized_message.match?(pattern) }
        I18n.t("chat.errors.rate_limited")
      elsif TEMPORARY_PROVIDER_PATTERNS.any? { |pattern| normalized_message.match?(pattern) }
        I18n.t("chat.errors.temporarily_unavailable")
      elsif AUTH_CONFIGURATION_PATTERNS.any? { |pattern| normalized_message.match?(pattern) }
        I18n.t("chat.errors.misconfigured")
      else
        I18n.t("chat.errors.default")
      end
    end

    def parsed_error_payload
      return {} if error.blank?
      return error if error.is_a?(Hash)

      parsed = JSON.parse(error)
      parsed.is_a?(Hash) ? parsed : {}
    rescue JSON::ParserError, TypeError
      {}
    end

    def error_message_for(error)
      error.respond_to?(:message) ? error.message.to_s : error.to_s
    rescue StandardError
      ""
    end

    def parsed_legacy_error_message
      parsed = JSON.parse(error)
      parsed.is_a?(String) ? parsed : nil
    rescue JSON::ParserError, TypeError
      nil
    end

    def assistant
      @assistant ||= Assistant.for_chat(self)
    end
end

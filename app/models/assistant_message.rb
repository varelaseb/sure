class AssistantMessage < Message
  PROGRESS_HEARTBEAT_INTERVAL = 10.seconds

  validates :ai_model, presence: true

  def role
    "assistant"
  end

  # Marks that the reply's job runs, where the watchdog's time starts (Chat#handle_undelivered_response!).
  def started!
    now = Time.current
    update_columns(updated_at: now > created_at ? now : created_at + 0.001)
  end

  def started? = updated_at > created_at

  # The time one of its requests waited for its model host isn't the reply's, so the watchdog's time
  # starts that much later.
  def waited!(seconds)
    update_columns(updated_at: updated_at + seconds) if persisted? && seconds.positive?
  end

  # What its requests are known by at a local model host's gate: one chat can have two replies at once.
  def gate_id = "reply:#{id}"

  # Persists the reply's current status line (for reopen on any device) and broadcasts it live.
  # Conditional UPDATE prevents resurrecting or broadcasting a row the watchdog already cleared or failed.
  def report_progress!(text)
    return false if destroyed? || frozen? || !pending? || text.blank?
    return false unless persisted?

    now = Time.current
    if progress == text && updated_at.present? && updated_at > now - PROGRESS_HEARTBEAT_INTERVAL
      return true
    end

    updated = self.class.where(id: id, status: :pending).update_all(progress: text, updated_at: now).positive?
    return false unless updated

    changed_text = progress != text
    write_attribute(:progress, text)
    write_attribute(:updated_at, now)
    clear_attribute_changes(%w[progress updated_at])
    chat.broadcast_pending_status(self, text) if changed_text
    true
  end

  # Appends words while keeping the reply in progress so the status line stays visible below them.
  # Serializes with the watchdog via row lock so a cleared or failed bubble is never resurrected.
  def stream_text!(text, progress: nil)
    return false if destroyed? || frozen? || !pending?

    unless persisted?
      self.content = "#{content}#{text}"
      self.progress = progress unless progress.nil?
      return save!
    end

    with_lock do
      next false unless pending?

      self.content = "#{content}#{text}"
      self.progress = progress unless progress.nil?
      save!
    end
  rescue ActiveRecord::RecordNotFound
    false
  end

  # Marks an in-progress reply finished, clears its status line, and broadcasts the final bubble.
  def finish!
    return false if destroyed? || frozen? || !pending?
    return false unless persisted?

    with_lock do
      next false unless pending?

      update!(status: :complete, progress: nil)
    end
  rescue ActiveRecord::RecordNotFound
    false
  end

  # Marks an in-progress reply failed, clears its status line, and broadcasts the update.
  def fail!
    return false if destroyed? || frozen?
    return false unless persisted?

    with_lock do
      next false unless pending?

      update!(status: :failed, progress: nil)
    end
  rescue ActiveRecord::RecordNotFound
    false
  end

  # Appends streamed (or, for non-streaming providers, whole) response text.
  #
  # Returns false without saving if the bubble is no longer awaiting a response.
  # The watchdog runs in the *web* process and may have destroyed or failed this
  # message while the job was still waiting on a slow model; the job holds its
  # own in-memory copy and would otherwise silently resurrect a bubble the user
  # has already been told failed. Re-checked once, on the first append — later
  # appends stay in-memory cheap.
  def append_text!(text)
    return false if destroyed? || frozen?
    return false if pending? && !claim!

    self.content += text
    save!
  end

  private

    # Flips pending -> complete with a conditional UPDATE, so the check and the
    # state change cannot be separated by the watchdog's write. Returns false if
    # the row is already gone or `failed`, meaning this turn lost the race and
    # must not write. A plain read-then-save would leave a window in which the
    # watchdog demotes the row between the two, and the late content would land
    # on a bubble the user was already told had failed.
    #
    # Only reached on the first append (later ones are no longer `pending`), so
    # a streaming response pays for this once, not once per chunk.
    def claim!
      return true unless persisted?

      claimed = self.class.where(id: id, status: :pending).update_all(status: "complete").positive?
      self.status = :complete if claimed
      claimed
    end
end

require "test_helper"

class AssistantMessageTest < ActiveSupport::TestCase
  setup do
    @chat = chats(:one)
  end

  test "broadcasts append after creation" do
    message = AssistantMessage.create!(chat: @chat, content: "Hello from assistant", ai_model: "gpt-4.1")
    message.update!(content: "updated")

    streams = capture_turbo_stream_broadcasts(@chat)
    assert_equal 2, streams.size
    assert_equal "append", streams.first["action"]
    assert_equal @chat.messages_target, streams.first["target"]
    assert_equal "update", streams.last["action"]
    assert_equal "assistant_message_#{message.id}", streams.last["target"]
  end

  test "append_text! streams into a pending bubble" do
    message = AssistantMessage.create!(chat: @chat, content: "", ai_model: "gpt-4.1", status: :pending)

    assert message.append_text!("Hello")
    assert_equal "Hello", message.reload.content
    assert message.complete?
  end

  # The watchdog runs in the web process; a slow job holds its own copy of the
  # message and must not resurrect a bubble the user was already told failed.
  test "append_text! refuses to resurrect a bubble the watchdog already cleared" do
    message = AssistantMessage.create!(chat: @chat, content: "", ai_model: "gpt-4.1", status: :pending)
    job_copy = AssistantMessage.find(message.id)

    message.destroy!

    assert_not job_copy.append_text!("late response")
    assert_not Message.exists?(job_copy.id)
  end

  test "append_text! refuses to resurrect a bubble the watchdog demoted to failed" do
    message = AssistantMessage.create!(chat: @chat, content: "", ai_model: "gpt-4.1", status: :pending)
    job_copy = AssistantMessage.find(message.id)

    message.update_columns(status: "failed")

    assert_not job_copy.append_text!("late response")
    assert_equal "failed", message.reload.status
    assert_equal "", message.content
  end

  # Only the first append claims the row, so a streaming response does not pay
  # for the conditional UPDATE on every chunk.
  test "append_text! claims the pending row once, then appends in place" do
    message = AssistantMessage.create!(chat: @chat, content: "", ai_model: "gpt-4.1", status: :pending)

    assert message.append_text!("Hello")
    assert message.append_text!(" world")

    assert_equal "Hello world", message.reload.content
    assert message.complete?
  end

  test "broadcasts remove after destroy so a failed turn's bubble is cleared" do
    message = AssistantMessage.create!(chat: @chat, content: "Hello from assistant", ai_model: "gpt-4.1")
    message.destroy!

    streams = capture_turbo_stream_broadcasts(@chat)
    assert_equal "remove", streams.last["action"]
    assert_equal "assistant_message_#{message.id}", streams.last["target"]
  end

  test "report_progress!, stream_text!, and finish! keep status live until complete" do
    message = AssistantMessage.create!(chat: @chat, content: "", ai_model: "gpt-4.1", status: :pending)

    assert message.report_progress!("Creating a rule for Rappi")
    assert_equal "Creating a rule for Rappi", message.reload.progress
    assert_equal "Creating a rule for Rappi", @chat.pending_status(message)

    assert message.stream_text!("Previews look clean.", progress: "Applying the rule to 23 transactions")
    assert message.reload.pending?
    assert_equal "Previews look clean.", message.content
    assert_equal "Applying the rule to 23 transactions", message.progress

    assert message.finish!
    assert message.reload.complete?
    assert_nil message.progress
  end

  test "report_progress! skips duplicate writes within heartbeat window and refreshes updated_at after it" do
    message = AssistantMessage.create!(chat: @chat, content: "", ai_model: "gpt-4.1", status: :pending)

    before = capture_turbo_stream_broadcasts(@chat).size
    assert message.report_progress!("Thinking ...")
    assert_equal 1, capture_turbo_stream_broadcasts(@chat).size - before
    first_updated_at = message.reload.updated_at

    # Same text within 10s: no write, no broadcast
    travel 3.seconds do
      before = capture_turbo_stream_broadcasts(@chat).size
      assert message.report_progress!("Thinking ...")
      assert_equal before, capture_turbo_stream_broadcasts(@chat).size
      assert_equal first_updated_at.to_i, message.reload.updated_at.to_i
    end

    # Same text past 10s: refreshes updated_at for watchdog without rebroadcasting
    travel 15.seconds do
      before = capture_turbo_stream_broadcasts(@chat).size
      assert message.report_progress!("Thinking ...")
      assert_equal before, capture_turbo_stream_broadcasts(@chat).size
      assert_operator message.reload.updated_at, :>, first_updated_at
    end
  end

  test "report_progress!, stream_text!, and finish! refuse to resurrect or broadcast a watchdog-destroyed bubble" do
    message = AssistantMessage.create!(chat: @chat, content: "", ai_model: "gpt-4.1", status: :pending)
    job_copy = AssistantMessage.find(message.id)

    message.destroy!

    before = capture_turbo_stream_broadcasts(@chat).size
    assert_not job_copy.report_progress!("Creating a rule for Rappi")
    assert_not job_copy.stream_text!("late response")
    assert_not job_copy.finish!

    assert_equal before, capture_turbo_stream_broadcasts(@chat).size
    assert_not Message.exists?(job_copy.id)
  end

  test "report_progress!, stream_text!, and finish! refuse to overwrite a watchdog-failed bubble" do
    message = AssistantMessage.create!(chat: @chat, content: "partial", ai_model: "gpt-4.1", status: :pending)
    job_copy = AssistantMessage.find(message.id)

    message.update_columns(status: "failed", progress: nil)

    before = capture_turbo_stream_broadcasts(@chat).size
    assert_not job_copy.report_progress!("Creating a rule for Rappi")
    assert_not job_copy.stream_text!(" more text")
    assert_not job_copy.finish!

    assert_equal before, capture_turbo_stream_broadcasts(@chat).size
    message.reload
    assert message.failed?
    assert_nil message.progress
    assert_equal "partial", message.content
  end

  test "fail! marks a pending message failed, clears progress, and broadcasts the update" do
    message = AssistantMessage.create!(chat: @chat, content: "partial", ai_model: "gpt-4.1", status: :pending, progress: "Writing")

    before = capture_turbo_stream_broadcasts(@chat).size
    assert message.fail!
    streams = capture_turbo_stream_broadcasts(@chat)[before..]

    message.reload
    assert message.failed?
    assert_nil message.progress
    assert_equal 1, streams.size
    assert_equal "update", streams.first["action"]
    assert_equal "assistant_message_#{message.id}", streams.first["target"]
    assert_not_includes streams.first.to_html, "data-testid=\"assistant-status\""
  end
end

require "test_helper"

class UserMessageTest < ActiveSupport::TestCase
  setup do
    @chat = chats(:one)
  end

  test "requests assistant response after creation" do
    @chat.expects(:ask_assistant_later).once

    message = UserMessage.create!(chat: @chat, content: "Hello from user", ai_model: "gpt-4.1")
    message.update!(content: "updated")

    streams = capture_turbo_stream_broadcasts(@chat)
    assert_equal 2, streams.size
    assert_equal "append", streams.first["action"]
    assert_equal @chat.messages_target, streams.first["target"]
    assert_equal "update", streams.last["action"]
    assert_equal "user_message_#{message.id}", streams.last["target"]
  end

  test "pending steering message skips ask_assistant_later and messages append, updating steer queue instead" do
    @chat.expects(:ask_assistant_later).never

    message = UserMessage.create!(chat: @chat, content: "Skip transfers", ai_model: "gpt-4.1", status: :pending)
    assert message.pending?

    streams = capture_turbo_stream_broadcasts(@chat)
    assert_equal 1, streams.size
    assert_equal "replace", streams.first["action"]
    assert_equal @chat.steer_queue_target, streams.first["target"]
    assert_includes streams.first.to_html, "Skip transfers"
  end

  test "pending steering message still requires non-blank content" do
    message = UserMessage.new(chat: @chat, content: "   ", ai_model: "gpt-4.1", status: :pending)

    assert_not message.valid?
    assert_includes message.errors[:content], "can't be blank"
  end
end

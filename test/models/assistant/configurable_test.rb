require "test_helper"

class AssistantConfigurableTest < ActiveSupport::TestCase
  test "returns dashboard configuration by default" do
    chat = chats(:one)

    config = Assistant.config_for(chat)

    assert_not_empty config[:functions]
    assert config[:instructions].start_with?(Assistant::Configurable::STATIC_INSTRUCTIONS)
  end

  test "returns intro configuration without functions" do
    chat = chats(:intro)

    config = Assistant.config_for(chat)

    assert_equal [], config[:functions]
    assert_includes config[:instructions], "stage of life"
  end

  test "instructions start with the byte-stable static block and end with session context" do
    chat = chats(:one)

    instructions = Assistant.config_for(chat)[:instructions]

    assert instructions.start_with?(Assistant::Configurable::STATIC_INSTRUCTIONS)
    assert_operator instructions.index("## Session context"), :>=, Assistant::Configurable::STATIC_INSTRUCTIONS.length
    assert_includes instructions, "Today's date: #{Date.current}"
  end

  test "a family's chat_system override replaces the static block but keeps session context" do
    chat = chats(:one)
    chat.user.family.update!(ai_prompt_chat_system: "CUSTOM IDENTITY")

    instructions = Assistant.config_for(chat)[:instructions]

    assert instructions.start_with?("CUSTOM IDENTITY")
    assert_not_includes instructions, Assistant::Configurable::STATIC_INSTRUCTIONS
    assert_includes instructions, "## Session context"
    assert_includes instructions, "Today's date: #{Date.current}"
    assert_includes instructions, "Tool rounds: #{Assistant::Responder.max_tool_call_iterations} for this answer"
  end

  test "session context lists accounts and categories for a typical family" do
    chat = chats(:one)
    family = chat.user.family

    # The roster only itemizes when the model's context window is comfortable
    Setting.stubs(:llm_context_window).returns(128_000)

    instructions = Assistant.config_for(chat)[:instructions]

    visible_account = chat.user.accessible_accounts.visible.first

    assert_includes instructions, "### Accounts"
    assert_includes instructions, visible_account.name
    assert_includes instructions, "### Categories"
    assert_includes instructions, family.categories.first.name
    assert_includes instructions, "Uncategorized"
  end

  test "session context collapses to counts for large account rosters" do
    chat = chats(:one)
    user = chat.user

    Setting.stubs(:llm_context_window).returns(128_000)

    26.times do |i|
      user.family.accounts.create!(
        name: "Roster Account #{i}",
        balance: 100,
        currency: "USD",
        accountable: Depository.new
      )
    end

    instructions = Assistant.config_for(chat)[:instructions]

    assert_match(/\d+ accounts:/, instructions)
    assert_not_includes instructions, "Roster Account 1:"
  end

  test "session context collapses to counts on small context windows" do
    chat = chats(:one)

    Setting.stubs(:llm_context_window).returns(2048)

    instructions = Assistant.config_for(chat)[:instructions]

    assert_match(/\d+ accounts:/, instructions)
    assert_match(/\d+ categories\./, instructions)
  end

  test "session context tells the model the instance's round limit" do
    with_env_overrides("ASSISTANT_MAX_TOOL_CALL_ITERATIONS" => "3") do
      assert_includes Assistant.config_for(chats(:one))[:instructions], "Tool rounds: 3 for this answer"
    end
  end

  test "every chat's prompt carries its own user's memory whole in the session context tail" do
    chat = chats(:one)
    Assistant::Memory.new(chat.user).update(strategy: "Pay the highest interest debt first.\nKeep each month positive.", other: "File taxes by April.")
    Assistant::Memory.new(chats(:two).user).update(strategy: "Pay order: family loan first.")

    instructions = Assistant.config_for(chat)[:instructions]

    assert_operator instructions.index("### Memory"), :>, instructions.index("## Session context")
    assert_includes instructions, "Pay the highest interest debt first.\nKeep each month positive."
    assert_includes instructions, "File taxes by April."
    assert_not_includes instructions, "family loan"
  end

  test "a family prompt override and the intro prompt still carry the memory" do
    chat = chats(:one)
    chat.user.family.update!(ai_prompt_chat_system: "CUSTOM IDENTITY")
    Assistant::Memory.new(chat.user).update(strategy: "Highest interest first.")
    Assistant::Memory.new(chats(:intro).user).update(other: "Call the bank on Monday.")

    assert_includes Assistant.config_for(chat)[:instructions], "Highest interest first."
    assert_includes Assistant.config_for(chats(:intro))[:instructions], "Call the bank on Monday."
  end

  test "default static prompt directs searching past chats on demand and separates historical from live figures" do
    prompt = Assistant::Configurable::STATIC_INSTRUCTIONS

    assert_match(/search past chats on demand/i, prompt)
    assert_match(/live tool result.*past chat/i, prompt)
    assert_match(/historical figure from a past chat to its date/i, prompt)
    refute_includes prompt, "search_past_chats"
    refute_includes prompt, "read_past_chat"
  end
end

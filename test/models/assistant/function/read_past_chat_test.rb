require "test_helper"

class Assistant::Function::ReadPastChatTest < ActiveSupport::TestCase
  FunctionRequest = Provider::LlmConcept::ChatFunctionRequest

  setup do
    @owner = users(:family_admin)
    @member = users(:family_member)
    @other_family_user = users(:statements_owner)
    @owner.chats.destroy_all
    @member.chats.destroy_all
    Assistant::TokenBudget.stubs(:small_context?).returns(false)
  end

  test "is registered for default users, guests, and without preview or AI feature gating" do
    assert_includes Assistant.function_classes, Assistant::Function::ReadPastChat
    assert_includes Assistant.function_classes(@owner), Assistant::Function::ReadPastChat
    assert_includes Assistant.function_classes(family_guest), Assistant::Function::ReadPastChat
    assert_nil Assistant::Function::ReadPastChat.ai_feature
    assert_equal false, Assistant::Function::ReadPastChat.changes_data
  end

  test "exposes non-strict schema with required chat_id and optional pagination cursors" do
    fn = Assistant::Function::ReadPastChat.new(@owner)
    definition = fn.to_definition
    schema = definition[:params_schema]

    assert_equal "read_past_chat", definition[:name]
    assert_equal false, definition[:strict]
    assert_equal [ "chat_id" ], schema[:required]
    assert_equal false, schema[:additionalProperties]
    assert_equal %w[after_message_id around_message_id before_message_id chat_id limit], schema[:properties].keys.map(&:to_s).sort
    assert_includes definition[:description], "around_message_id"
    assert_includes definition[:description], "has_earlier"
    assert_match(/never current/i, definition[:description])
  end

  test "progress_label names own chat title cleanly and never leaks another user's title or UUIDs" do
    own_chat = create_chat(@owner, title: "Car loan payoff plan", created_at: 2.days.ago)
    long_chat = create_chat(@owner, title: "A" * 90, created_at: 2.days.ago)
    uuid_title_chat = create_chat(@owner, title: "Chat #{SecureRandom.uuid}", created_at: 2.days.ago)
    braces_title_chat = create_chat(@owner, title: "{\"raw\":1}", created_at: 2.days.ago)
    member_chat = create_chat(@member, title: "Secret Anniversary Gift", created_at: 2.days.ago)

    owner_fn = Assistant::Function::ReadPastChat.new(@owner)
    member_fn = Assistant::Function::ReadPastChat.new(@member)
    missing_id = SecureRandom.uuid

    assert_equal "Reading past chat Car loan payoff plan", owner_fn.progress_label("chat_id" => own_chat.id)

    long_label = owner_fn.progress_label("chat_id" => long_chat.id)
    assert long_label.start_with?("Reading past chat A")
    assert_operator long_label.delete_prefix("Reading past chat ").length, :<=, 60

    # Unsafe own titles fall back cleanly
    assert_equal "Reading a past chat", owner_fn.progress_label("chat_id" => uuid_title_chat.id)
    assert_equal "Reading a past chat", owner_fn.progress_label("chat_id" => braces_title_chat.id)

    # Another user's chat_id (including same-family admin looking up a member's chat) never leaks title
    admin_label = owner_fn.progress_label("chat_id" => member_chat.id)
    assert_equal "Reading a past chat", admin_label
    refute_includes admin_label, "Secret Anniversary Gift"
    refute_includes admin_label, member_chat.id

    member_label = member_fn.progress_label("chat_id" => own_chat.id)
    assert_equal "Reading a past chat", member_label
    refute_includes member_label, "Car loan payoff plan"

    # Missing, invalid, or nil chat_id falls back without leaking UUIDs or tool names
    [ {}, nil, { "chat_id" => missing_id }, { "chat_id" => "not-a-uuid" }, { "chat_id" => 123 } ].each do |params|
      label = owner_fn.progress_label(params)
      assert_equal "Reading a past chat", label
      refute_includes label, missing_id
      refute_includes label, owner_fn.name
    end
  end

  test "reads bounded chronological turns and supports around/before/after paging" do
    chat = create_chat(@owner, title: "Mortgage comparison", created_at: 5.days.ago)
    turns = 5.times.map do |i|
      add_turn(chat, i.even? ? :user : :assistant, "Turn #{i} details about mortgage terms.", at: 5.days.ago + i.minutes)
    end

    fn = Assistant::Function::ReadPastChat.new(@owner)

    around = fn.call("chat_id" => chat.id, "around_message_id" => turns[2].id, "limit" => 3)
    assert_equal chat.id, around[:chat_id]
    assert_equal Assistant::PageLink.record(chat), around[:url]
    assert_equal [ turns[1].id, turns[2].id, turns[3].id ], around[:turns].map { |t| t[:message_id] }
    assert_equal true, around[:has_earlier]
    assert_equal true, around[:has_later]

    earlier = fn.call("chat_id" => chat.id, "before_message_id" => around[:earliest_message_id], "limit" => 2)
    assert_equal [ turns[0].id ], earlier[:turns].map { |t| t[:message_id] }
    assert_equal false, earlier[:has_earlier]

    later = fn.call("chat_id" => chat.id, "after_message_id" => around[:latest_message_id], "limit" => 2)
    assert_equal [ turns[4].id ], later[:turns].map { |t| t[:message_id] }
    assert_equal false, later[:has_later]
  end

  test "reads original raw turns from compacted chats" do
    chat = create_chat(@owner, title: "401k rollover", created_at: 10.days.ago)
    early = add_turn(chat, :user, "We selected Vanguard Admiral shares because of the 0.04% expense ratio.", at: 10.days.ago)
    later = add_turn(chat, :assistant, "Sounds good, we will revisit next quarter.", at: 1.day.ago)
    chat.update!(history_summary: "Compacted summary.", history_summary_through: 5.days.ago)

    result = Assistant::Function::ReadPastChat.new(@owner).call("chat_id" => chat.id, "around_message_id" => early.id)
    assert_equal [ early.id, later.id ], result[:turns].map { |t| t[:message_id] }
    assert_includes result[:turns].first[:content], "Vanguard Admiral"
  end

  test "returns identical generic not-found error through FunctionToolCaller for other users, missing, and invalid chat_ids" do
    owner_chat = create_chat(@owner, title: "Owner secret", created_at: 2.days.ago)
    add_turn(owner_chat, :user, "Private note.", at: 2.days.ago)

    member_chat = create_chat(@member, title: "Member secret", created_at: 2.days.ago)
    add_turn(member_chat, :user, "Member private note.", at: 2.days.ago)

    missing_response = invoke_read(@owner, SecureRandom.uuid)
    invalid_response = invoke_read(@owner, "not-a-uuid")
    admin_reading_member = invoke_read(@owner, member_chat.id)
    member_reading_owner = invoke_read(@member, owner_chat.id)
    other_family_reading_owner = invoke_read(@other_family_user, owner_chat.id)

    [ invalid_response, admin_reading_member, member_reading_owner, other_family_reading_owner ].each do |resp|
      assert_equal missing_response, resp
      assert_equal "No such record, or it is not one you have access to", resp["error"]
      refute_match(/SELECT|chats|user_id/i, resp.to_json)
    end
  end

  private
    def invoke_read(user, chat_id)
      caller = Assistant::FunctionToolCaller.new([ Assistant::Function::ReadPastChat.new(user) ])
      request = FunctionRequest.new(
        id: "call_read",
        call_id: "call_read",
        function_name: "read_past_chat",
        function_args: { chat_id: chat_id }.to_json
      )
      caller.fulfill_requests([ request ]).first.function_result
    end

    def create_chat(user, title:, created_at:)
      user.chats.create!(title: title, created_at: created_at, updated_at: created_at)
    end

    def add_turn(chat, role, content, at:)
      klass = role == :user ? UserMessage : AssistantMessage
      klass.create!(
        chat: chat,
        content: content,
        ai_model: "gpt-4.1",
        status: :complete,
        created_at: at,
        updated_at: at
      )
    end
end

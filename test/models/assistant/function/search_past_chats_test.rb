require "test_helper"

class Assistant::Function::SearchPastChatsTest < ActiveSupport::TestCase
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
    assert_includes Assistant.function_classes, Assistant::Function::SearchPastChats
    assert_includes Assistant.function_classes(@owner), Assistant::Function::SearchPastChats
    assert_includes Assistant.function_classes(family_guest), Assistant::Function::SearchPastChats
    assert_nil Assistant::Function::SearchPastChats.ai_feature
    assert_equal false, Assistant::Function::SearchPastChats.changes_data
  end

  test "exposes non-strict schema with optional query, date bounds, limit, and sort enum" do
    fn = Assistant::Function::SearchPastChats.new(@owner)
    definition = fn.to_definition
    schema = definition[:params_schema]

    assert_equal "search_past_chats", definition[:name]
    assert_equal false, definition[:strict]
    assert_equal [], schema[:required]
    assert_equal false, schema[:additionalProperties]
    assert_equal %w[after before limit query sort], schema[:properties].keys.map(&:to_s).sort
    assert_equal %w[relevance recent], schema[:properties][:sort][:enum]
    assert_includes definition[:description], "read_past_chat"
    assert_includes definition[:description], "url"
    assert_match(/never current/i, definition[:description])
  end

  test "progress_label uses plain words for named query, recent browse, and unsafe fallback" do
    fn = Assistant::Function::SearchPastChats.new(@owner)
    uuid = SecureRandom.uuid

    assert_equal "Searching past chats for car loan", fn.progress_label("query" => "car loan")
    assert_equal "Searching past chats for car loan", fn.progress_label("query" => "  car   loan ")
    assert_equal "Checking recent past chats", fn.progress_label({})
    assert_equal "Checking recent past chats", fn.progress_label(nil)
    assert_equal "Checking recent past chats", fn.progress_label("query" => "")
    assert_equal "Checking recent past chats", fn.progress_label("query" => "   ")
    assert_equal "Checking recent past chats", fn.progress_label("after" => "2026-04-01")

    uuid_label = fn.progress_label("query" => "find #{uuid}")
    assert_equal "Searching past chats", uuid_label
    refute_includes uuid_label, uuid
    refute_includes uuid_label, fn.name

    assert_equal "Searching past chats", fn.progress_label("query" => "{\"raw\":1}")
    assert_equal "Searching past chats", fn.progress_label("query" => [ "nested" ])
  end

  test "Assistant::Builtin passes active chat to exclude it while chat: nil includes all user chats" do
    active_chat = create_chat(@owner, title: "Active car loan", created_at: 1.hour.ago)
    add_turn(active_chat, :user, "What should we do about the car loan?", at: 1.hour.ago)

    past_chat = create_chat(@owner, title: "Earlier car loan", created_at: 3.days.ago)
    add_turn(past_chat, :user, "We postponed paying off the car loan to keep our emergency reserve.", at: 3.days.ago)

    # Builtin instantiates functions with chat: active_chat
    builtin = Assistant.for_chat(active_chat)
    caller = builtin.send(:function_tool_caller)
    request = FunctionRequest.new(
      id: "call_1",
      call_id: "call_1",
      function_name: "search_past_chats",
      function_args: { query: "car loan" }.to_json
    )

    in_app_result = caller.fulfill_requests([ request ]).first.function_result
    assert_equal [ past_chat.id ], in_app_result["results"].map { |r| r["chat_id"] }
    assert_equal Assistant::PageLink.record(past_chat), in_app_result["results"].first["url"]

    # 1-arg / MCP instantiation leaves chat: nil so no active chat is excluded
    mcp_result = Assistant::Function::SearchPastChats.new(@owner).call("query" => "car loan")
    assert_equal [ active_chat.id, past_chat.id ], mcp_result[:results].map { |r| r[:chat_id] }
  end

  test "isolates search across same-family members, admins, and other families" do
    owner_chat = create_chat(@owner, title: "Private severance plan", created_at: 2.days.ago)
    add_turn(owner_chat, :user, "Decided to hold the severance bonus in cash.", at: 2.days.ago)

    member_chat = create_chat(@member, title: "Member private savings", created_at: 2.days.ago)
    add_turn(member_chat, :user, "Saving quietly for an anniversary trip.", at: 2.days.ago)

    assert_equal 0, Assistant::Function::SearchPastChats.new(@member).call("query" => "severance")[:result_count]
    assert_equal 0, Assistant::Function::SearchPastChats.new(@owner).call("query" => "anniversary")[:result_count]
    assert_equal 0, Assistant::Function::SearchPastChats.new(@other_family_user).call("query" => "severance")[:result_count]
  end

  test "bad ISO date surfaces a YYYY-MM-DD retry hint through FunctionToolCaller" do
    caller = Assistant::FunctionToolCaller.new([ Assistant::Function::SearchPastChats.new(@owner) ])
    request = FunctionRequest.new(
      id: "call_bad_date",
      call_id: "call_bad_date",
      function_name: "search_past_chats",
      function_args: { after: "04/01/2026" }.to_json
    )

    result = caller.fulfill_requests([ request ]).first.function_result
    assert result["error"].present?
    assert_includes result["hint"], "YYYY-MM-DD"
  end

  test "searches original raw turns of compacted chats" do
    chat = create_chat(@owner, title: "Lease renewal", created_at: 10.days.ago)
    early = add_turn(chat, :user, "We agreed to renew the lease for 12 months instead of buying.", at: 10.days.ago)
    add_turn(chat, :user, "Latest check-in.", at: 1.day.ago)
    chat.update!(history_summary: "Short summary without marker_details.", history_summary_through: 5.days.ago)

    result = Assistant::Function::SearchPastChats.new(@owner).call("query" => "renew lease")
    assert_equal [ chat.id ], result[:results].map { |r| r[:chat_id] }
    assert_equal early.id, result[:results].first[:matches].first[:message_id]
  end

  private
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

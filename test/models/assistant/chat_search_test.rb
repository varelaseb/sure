require "test_helper"

class Assistant::ChatSearchTest < ActiveSupport::TestCase
  setup do
    @owner = users(:family_admin)
    @member = users(:family_member)
    @other_family_user = users(:statements_owner)
    @super_admin = users(:sure_support_staff)

    # Clear fixture chats for @owner so tests control the exact search corpus.
    @owner.chats.destroy_all
    @member.chats.destroy_all

    # Default to cloud context window unless a test explicitly tests local budgets.
    Assistant::TokenBudget.stubs(:small_context?).returns(false)
  end

  test "matches English stemmed forms and exact merchant or non-English tokens" do
    chat = create_chat(@owner, title: "Purchase planning", created_at: 2.days.ago)
    add_turn(chat, :user, "Why did we postpone the laptop upgrade?", at: 2.days.ago)
    add_turn(chat, :assistant, "You postponed it after comparing Bancolombia fees and Rappi cashback for la hipoteca.", at: 2.days.ago + 1.minute)

    search = Assistant::ChatSearch.new(@owner)

    stemmed = search.search(query: "postponing")
    assert_equal "fts", stemmed[:search_mode]
    assert_equal 1, stemmed[:result_count]
    assert_equal chat.id, stemmed[:results].first[:chat_id]
    assert_equal Assistant::PageLink.record(chat), stemmed[:results].first[:url]
    assert_equal Assistant::ChatSearch::EPISTEMIC_NOTE, stemmed[:note]

    merchant = search.search(query: "Rappi")
    assert_equal [ chat.id ], merchant[:results].map { |r| r[:chat_id] }

    spanish = search.search(query: "hipoteca")
    assert_equal [ chat.id ], spanish[:results].map { |r| r[:chat_id] }
  end

  test "gives chats.title weight A over body mentions and previews title-only matches" do
    body_chat = create_chat(@owner, title: "General budgeting", created_at: 1.day.ago)
    add_turn(body_chat, :user, "Should I refinance my mortgage soon?", at: 1.day.ago)

    title_chat = create_chat(@owner, title: "Mortgage Refinance Strategy", created_at: 2.days.ago)
    add_turn(title_chat, :user, "We decided to wait until rates drop below five percent.", at: 2.days.ago)

    result = Assistant::ChatSearch.new(@owner).search(query: "mortgage")
    assert_equal [ title_chat.id, body_chat.id ], result[:results].map { |r| r[:chat_id] }

    title_card = result[:results].first
    assert_equal 1, title_card[:matches].size
    assert_includes title_card[:matches].first[:excerpt], "wait until rates drop"
  end

  test "breaks relevance ties with gentle recency decay and supports sort recent" do
    older = create_chat(@owner, title: "Lease review", created_at: 60.days.ago)
    add_turn(older, :user, "We discussed the apartment lease renewal options.", at: 60.days.ago)

    newer = create_chat(@owner, title: "Housing check-in", created_at: 1.day.ago)
    add_turn(newer, :user, "We discussed the apartment lease renewal options.", at: 1.day.ago)

    # Identical body text: newer thread wins when title doesn't match "apartment"
    relevance = Assistant::ChatSearch.new(@owner).search(query: "apartment renewal")
    assert_equal [ newer.id, older.id ], relevance[:results].map { |r| r[:chat_id] }

    # Title match on "lease" makes older win by relevance, while sort: "recent" puts newer first
    by_relevance = Assistant::ChatSearch.new(@owner).search(query: "lease")
    assert_equal [ older.id, newer.id ], by_relevance[:results].map { |r| r[:chat_id] }

    by_recent = Assistant::ChatSearch.new(@owner).search(query: "lease", sort: "recent")
    assert_equal [ newer.id, older.id ], by_recent[:results].map { |r| r[:chat_id] }
  end

  test "handles websearch syntax, quotes, exclusions, and punctuation safely" do
    car_chat = create_chat(@owner, title: "Car purchase", created_at: 3.days.ago)
    add_turn(car_chat, :user, "Comparing a car loan versus paying cash for the Honda.", at: 3.days.ago)

    boat_chat = create_chat(@owner, title: "Boat thoughts", created_at: 2.days.ago)
    add_turn(boat_chat, :user, "Thinking about a boat loan this summer.", at: 2.days.ago)

    search = Assistant::ChatSearch.new(@owner)

    phrase = search.search(query: '"car loan" -boat')
    assert_equal [ car_chat.id ], phrase[:results].map { |r| r[:chat_id] }

    or_query = search.search(query: "Honda OR boat")
    assert_equal 2, or_query[:result_count]

    [ 'unclosed "quote', "!!! ??? (((", "'; DROP TABLE chats; --", "and or the" ].each do |weird|
      res = search.search(query: weird)
      assert_kind_of Array, res[:results]
      assert_equal Assistant::ChatSearch::EPISTEMIC_NOTE, res[:note]
    end
  end

  test "falls back to pg_trgm word_similarity for typos and partial multilingual stems only when FTS has fewer than limit hits" do
    mortgage_chat = create_chat(@owner, title: "Home financing", created_at: 3.days.ago)
    add_turn(mortgage_chat, :assistant, "We compared refinancing the mortgage at a fixed rate with Bancolombia.", at: 3.days.ago)

    typo = Assistant::ChatSearch.new(@owner).search(query: "morgage")
    assert_equal "fts_with_trigram_fallback", typo[:search_mode]
    assert_equal [ mortgage_chat.id ], typo[:results].map { |r| r[:chat_id] }
    assert_includes typo[:results].first[:matches].first[:excerpt], "mortgage"

    partial = Assistant::ChatSearch.new(@owner).search(query: "bancolomb")
    assert_equal "fts_with_trigram_fallback", partial[:search_mode]
    assert_equal [ mortgage_chat.id ], partial[:results].map { |r| r[:chat_id] }

    # When FTS already fills limit, trigram fallback does not run
    exact_chat_2 = create_chat(@owner, title: "Second mortgage note", created_at: 1.day.ago)
    add_turn(exact_chat_2, :user, "Another mortgage question.", at: 1.day.ago)

    filled = Assistant::ChatSearch.new(@owner).search(query: "mortgage", limit: 2)
    assert_equal "fts", filled[:search_mode]
    assert_equal 2, filled[:result_count]
  end

  test "trigram excerpt preserves match at the very end of a long message without dropping characters" do
    chat = create_chat(@owner, title: "Long financing note", created_at: 2.days.ago)
    padding = ("We reviewed several monthly cashflow scenarios and reserve targets. " * 5).strip
    ending = "Ultimately we settled on refinancing mortgage"
    long_content = "#{padding} #{ending}"
    assert_operator long_content.length, :>, 300
    add_turn(chat, :assistant, long_content, at: 2.days.ago)

    # Cloud 300-char snippet budget: leading ellipsis, exact ending preserved, no trailing ellipsis
    cloud = Assistant::ChatSearch.new(@owner).search(query: "morgage")
    assert_equal "fts_with_trigram_fallback", cloud[:search_mode]
    cloud_excerpt = cloud[:results].first[:matches].first[:excerpt]
    assert_operator cloud_excerpt.length, :<=, 300
    assert cloud_excerpt.start_with?("..."), "Expected leading ellipsis in #{cloud_excerpt.inspect}"
    assert cloud_excerpt.end_with?(ending), "Expected full ending preserved, got #{cloud_excerpt.inspect}"
    assert_not cloud_excerpt.end_with?("...")

    # Local 160-char snippet budget: same guarantee at tighter limit
    Assistant::TokenBudget.stubs(:small_context?).returns(true)
    local = Assistant::ChatSearch.new(@owner).search(query: "morgage")
    local_excerpt = local[:results].first[:matches].first[:excerpt]
    assert_operator local_excerpt.length, :<=, 160
    assert local_excerpt.start_with?("...")
    assert local_excerpt.end_with?(ending), "Expected full ending preserved under local budget, got #{local_excerpt.inspect}"
    assert_not local_excerpt.end_with?("...")

    # Middle match in a long message gets both leading and trailing ellipses within max_chars
    Assistant::TokenBudget.stubs(:small_context?).returns(false)
    mid_chat = create_chat(@owner, title: "Middle note", created_at: 1.day.ago)
    mid_content = "#{padding} Bancolombia wire details #{padding}"
    add_turn(mid_chat, :assistant, mid_content, at: 1.day.ago)

    mid = Assistant::ChatSearch.new(@owner).search(query: "bancolomb")
    mid_excerpt = mid[:results].first[:matches].first[:excerpt]
    assert_operator mid_excerpt.length, :<=, 300
    assert mid_excerpt.start_with?("...")
    assert mid_excerpt.end_with?("...")
    assert_includes mid_excerpt, "Bancolombia"
  end

  test "trigram fallback matches thread titles via title_hits" do
    title_chat = create_chat(@owner, title: "Bancolombia Transfer Strategy", created_at: 2.days.ago)
    add_turn(title_chat, :user, "We should compare international fees before sending funds.", at: 2.days.ago)

    res = Assistant::ChatSearch.new(@owner).search(query: "bancolomb")
    assert_equal "fts_with_trigram_fallback", res[:search_mode]
    assert_equal [ title_chat.id ], res[:results].map { |r| r[:chat_id] }
  end

  test "blank query browses recent threads ordered by latest completed message and respects after/before ISO dates" do
    old_chat = create_chat(@owner, title: "Old January chat", created_at: Time.utc(2026, 1, 10, 10, 0))
    add_turn(old_chat, :user, "January question", at: Time.utc(2026, 1, 10, 10, 0))

    mid_chat = create_chat(@owner, title: "June vacation chat", created_at: Time.utc(2026, 6, 15, 10, 0))
    add_turn(mid_chat, :user, "Planning flights", at: Time.utc(2026, 6, 15, 10, 0))
    latest_mid = add_turn(mid_chat, :assistant, "Booked refundable flights for July.", at: Time.utc(2026, 6, 15, 10, 5))

    new_chat = create_chat(@owner, title: "December tax chat", created_at: Time.utc(2026, 12, 5, 10, 0))
    add_turn(new_chat, :user, "Year-end tax loss harvesting", at: Time.utc(2026, 12, 5, 10, 0))

    search = Assistant::ChatSearch.new(@owner)

    recent = search.search(query: nil)
    assert_equal "recent", recent[:search_mode]
    assert_equal [ new_chat.id, mid_chat.id, old_chat.id ], recent[:results].map { |r| r[:chat_id] }
    assert_equal latest_mid.id, recent[:results][1][:matches].first[:message_id]
    assert_equal "assistant", recent[:results][1][:matches].first[:role]
    assert_includes recent[:results][1][:matches].first[:excerpt], "refundable flights"

    bounded = search.search(query: "", after: "2026-06-01", before: "2026-06-30")
    assert_equal "recent", bounded[:search_mode]
    assert_equal [ mid_chat.id ], bounded[:results].map { |r| r[:chat_id] }

    query_bounded = search.search(query: "flights", after: "2026-07-01")
    assert_equal 0, query_bounded[:result_count]

    assert_raises(Date::Error) { search.search(after: "not-a-date") }
    assert_raises(Date::Error) { search.search(before: "2026-99-99") }
  end

  test "enforces strict per-user isolation across family members, admins, super admins, and other families" do
    owner_chat = create_chat(@owner, title: "Owner private bonus", created_at: 1.day.ago)
    add_turn(owner_chat, :user, "Keep my secret severance bonus discussion private.", at: 1.day.ago)

    member_chat = create_chat(@member, title: "Member private gift", created_at: 1.day.ago)
    add_turn(member_chat, :user, "Buying a surprise anniversary gift.", at: 1.day.ago)

    # Same-family admin cannot see member's chat; member cannot see admin's chat
    assert_equal 0, Assistant::ChatSearch.new(@owner).search(query: "anniversary")[:result_count]
    assert_equal 0, Assistant::ChatSearch.new(@member).search(query: "severance")[:result_count]
    assert_equal 0, Assistant::ChatSearch.new(@super_admin).search(query: "severance")[:result_count]
    assert_equal 0, Assistant::ChatSearch.new(@other_family_user).search(query: "severance")[:result_count]

    # Blank-query recent browse also stays strictly isolated
    assert_equal [ owner_chat.id ], Assistant::ChatSearch.new(@owner).search[:results].map { |r| r[:chat_id] }
    assert_equal [ member_chat.id ], Assistant::ChatSearch.new(@member).search[:results].map { |r| r[:chat_id] }

    # read_chat raises RecordNotFound identically for unauthorized, missing, and invalid UUIDs
    assert_raises(ActiveRecord::RecordNotFound) { Assistant::ChatSearch.new(@member).read_chat(chat_id: owner_chat.id) }
    assert_raises(ActiveRecord::RecordNotFound) { Assistant::ChatSearch.new(@owner).read_chat(chat_id: member_chat.id) }
    assert_raises(ActiveRecord::RecordNotFound) { Assistant::ChatSearch.new(@super_admin).read_chat(chat_id: owner_chat.id) }
    assert_raises(ActiveRecord::RecordNotFound) { Assistant::ChatSearch.new(@owner).read_chat(chat_id: SecureRandom.uuid) }
    assert_raises(ActiveRecord::RecordNotFound) { Assistant::ChatSearch.new(@owner).read_chat(chat_id: "not-a-uuid") }
  end

  test "excludes active chat when exclude_chat_id is set and includes all when nil" do
    active = create_chat(@owner, title: "Active emergency fund", created_at: 1.hour.ago)
    add_turn(active, :user, "Emergency fund target discussion.", at: 1.hour.ago)

    past = create_chat(@owner, title: "Past emergency fund", created_at: 5.days.ago)
    add_turn(past, :user, "Emergency fund savings decision.", at: 5.days.ago)

    in_app = Assistant::ChatSearch.new(@owner, exclude_chat_id: active.id)
    assert_equal [ past.id ], in_app.search(query: "emergency fund")[:results].map { |r| r[:chat_id] }
    assert_equal [ past.id ], in_app.search[:results].map { |r| r[:chat_id] }

    mcp = Assistant::ChatSearch.new(@owner)
    assert_equal [ active.id, past.id ], mcp.search(query: "emergency fund")[:results].map { |r| r[:chat_id] }
  end

  test "excludes pending, failed, debug, reasoning, tool_calls JSON, and chats.error from search and read" do
    chat = create_chat(@owner, title: "Account cleanup", created_at: 2.days.ago)
    chat.update!(error: { message: "provider_secret_error_token" })

    completed = add_turn(chat, :user, "Clean visible user question about groceries.", at: 2.days.ago)
    add_turn(chat, :assistant, "Pending draft about zeppelin.", at: 2.days.ago + 1.minute, status: :pending)
    add_turn(chat, :assistant, "Failed turn about xylophone.", at: 2.days.ago + 2.minutes, status: :failed)
    add_turn(chat, :assistant, "Debug note about quartz.", at: 2.days.ago + 3.minutes, debug: true)
    add_turn(chat, :assistant, "Internal reasoning about amethyst.", at: 2.days.ago + 4.minutes, reasoning: true)

    completed_reply = add_turn(chat, :assistant, "Groceries look steady this month.", at: 2.days.ago + 5.minutes)
    ToolCall.create!(
      message: completed_reply,
      provider_id: "call_1",
      provider_call_id: "call_1",
      type: "ToolCall",
      function_name: "get_accounts",
      function_arguments: { query: "obsidian_tool_arg" },
      function_result: { balance: "emerald_tool_result" }
    )

    search = Assistant::ChatSearch.new(@owner)
    %w[zeppelin xylophone quartz amethyst obsidian_tool_arg emerald_tool_result provider_secret_error_token].each do |noise|
      assert_equal 0, search.search(query: noise)[:result_count], "Expected noise term #{noise} to be excluded"
    end

    hit = search.search(query: "groceries")
    assert_equal 1, hit[:result_count]
    assert_equal 2, hit[:results].first[:message_count]

    read = search.read_chat(chat_id: chat.id)
    assert_equal 2, read[:message_count]
    assert_equal [ completed.id, completed_reply.id ], read[:turns].map { |t| t[:message_id] }
  end

  test "searches and reads original raw turns of compacted chats rather than history_summary" do
    chat = create_chat(@owner, title: "Retirement rollover", created_at: 10.days.ago)
    early_turn = add_turn(chat, :user, "We chose Vanguard Admiral shares for the 401k rollover because of the 0.04% expense ratio.", at: 10.days.ago)
    add_turn(chat, :assistant, "Noted, prioritizing low expense ratio index funds.", at: 10.days.ago + 1.minute)
    later_turn = add_turn(chat, :user, "Now let's review monthly contributions.", at: 1.day.ago)

    chat.update!(
      history_summary: "Compacted summary mentioning synthetic_summary_only_marker.",
      history_summary_through: 5.days.ago
    )

    search = Assistant::ChatSearch.new(@owner)
    hit = search.search(query: "Vanguard Admiral")
    assert_equal [ chat.id ], hit[:results].map { |r| r[:chat_id] }
    assert_equal early_turn.id, hit[:results].first[:matches].first[:message_id]

    # Summary-only text is not indexed as a turn
    assert_equal 0, search.search(query: "synthetic_summary_only_marker")[:result_count]

    # read_chat returns raw original turns including those before history_summary_through
    read = search.read_chat(chat_id: chat.id, around_message_id: early_turn.id)
    assert_includes read[:turns].map { |t| t[:message_id] }, early_turn.id
    assert_includes read[:turns].map { |t| t[:message_id] }, later_turn.id
    assert_includes read[:turns].first[:content], "Vanguard Admiral"
  end

  test "computes plain-text ts_headline excerpts with no HTML tags" do
    chat = create_chat(@owner, title: "Debt payoff", created_at: 1.day.ago)
    add_turn(chat, :assistant, "Paying down the highest interest credit card first saves over four hundred dollars in interest charges this year.", at: 1.day.ago)

    result = Assistant::ChatSearch.new(@owner).search(query: "credit card interest")
    excerpt = result[:results].first[:matches].first[:excerpt]

    assert_not_includes excerpt, "<b>"
    assert_not_includes excerpt, "</b>"
    assert_includes excerpt, "[credit]"
  end

  test "supports progressive turn-window paging with around, before, after, default, and char budget truncation" do
    chat = create_chat(@owner, title: "Long planning thread", created_at: 1.day.ago)
    turns = (1..12).map do |i|
      role = i.odd? ? :user : :assistant
      add_turn(chat, role, "Turn #{i}: detailed reasoning about milestone #{i}.", at: 1.day.ago + i.minutes)
    end

    search = Assistant::ChatSearch.new(@owner)

    # Default returns latest 10 turns in chronological order (cloud default)
    latest = search.read_chat(chat_id: chat.id)
    assert_equal 12, latest[:message_count]
    assert_equal turns.last(10).map(&:id), latest[:turns].map { |t| t[:message_id] }
    assert_equal true, latest[:has_earlier]
    assert_equal false, latest[:has_later]
    assert_equal turns[2].id, latest[:earliest_message_id]
    assert_equal turns[11].id, latest[:latest_message_id]
    assert_equal Assistant::PageLink.record(chat), latest[:url]
    assert_equal Assistant::ChatSearch::EPISTEMIC_NOTE, latest[:note]

    # around_message_id centers window on turn 6 (index 5) with limit 5 -> turns 4..8 (indices 3..7)
    around = search.read_chat(chat_id: chat.id, around_message_id: turns[5].id, limit: 5)
    assert_equal turns[3..7].map(&:id), around[:turns].map { |t| t[:message_id] }
    assert_equal true, around[:has_earlier]
    assert_equal true, around[:has_later]

    # around_message_id near start redistributes unused before-slots to after-side
    around_start = search.read_chat(chat_id: chat.id, around_message_id: turns[0].id, limit: 4)
    assert_equal turns[0..3].map(&:id), around_start[:turns].map { |t| t[:message_id] }
    assert_equal false, around_start[:has_earlier]
    assert_equal true, around_start[:has_later]

    # before_message_id pages strictly backward
    before = search.read_chat(chat_id: chat.id, before_message_id: turns[3].id, limit: 5)
    assert_equal turns[0..2].map(&:id), before[:turns].map { |t| t[:message_id] }
    assert_equal false, before[:has_earlier]
    assert_equal true, before[:has_later]

    # after_message_id pages strictly forward
    after = search.read_chat(chat_id: chat.id, after_message_id: turns[8].id, limit: 5)
    assert_equal turns[9..11].map(&:id), after[:turns].map { |t| t[:message_id] }
    assert_equal true, after[:has_earlier]
    assert_equal false, after[:has_later]

    # Unknown around_message_id falls back cleanly to latest turns
    fallback = search.read_chat(chat_id: chat.id, around_message_id: SecureRandom.uuid, limit: 3)
    assert_equal turns.last(3).map(&:id), fallback[:turns].map { |t| t[:message_id] }
  end

  test "scales search and read budgets between cloud and small_context local windows and truncates overlong turns" do
    # Create 7 matching chats, each with 3 matching long messages
    chats = (1..7).map do |i|
      c = create_chat(@owner, title: "Budget thread #{i}", created_at: i.days.ago)
      3.times do |j|
        add_turn(c, :assistant, "Budget detail #{i}-#{j} " + ("word " * 120), at: i.days.ago + j.minutes)
      end
      c
    end

    # Add a chat with a single 7,500-char turn to test char-budget truncation
    huge_chat = create_chat(@owner, title: "Huge transcript", created_at: 1.hour.ago)
    add_turn(huge_chat, :user, "Intro question.", at: 1.hour.ago)
    add_turn(huge_chat, :assistant, "A" * 7_500, at: 1.hour.ago + 1.minute)

    search = Assistant::ChatSearch.new(@owner)

    # Cloud window: default 5 threads (max 10), up to 2 snippets (~300 chars), read cap 6,000 chars
    Assistant::TokenBudget.stubs(:small_context?).returns(false)
    cloud_res = search.search(query: "Budget detail")
    assert_equal 5, cloud_res[:result_count]
    assert_equal 2, cloud_res[:results].first[:matches].size
    cloud_res[:results].first[:matches].each do |m|
      assert_operator m[:excerpt].length, :<=, 300
    end
    assert_equal 7, search.search(query: "Budget detail", limit: 20)[:result_count]

    cloud_huge = search.read_chat(chat_id: huge_chat.id)
    assert_equal 1, cloud_huge[:turns].size
    assert_equal 6_000, cloud_huge[:turns].first[:content].length
    assert cloud_huge[:turns].first[:content].end_with?("...")
    assert_equal true, cloud_huge[:has_earlier]

    # Local small_context window: default 3 threads (max 5), 1 snippet (~160 chars), read default 4 / max 8 / 1,600 chars
    Assistant::TokenBudget.stubs(:small_context?).returns(true)
    local_res = search.search(query: "Budget detail")
    assert_equal 3, local_res[:result_count]
    assert_equal 1, local_res[:results].first[:matches].size
    assert_operator local_res[:results].first[:matches].first[:excerpt].length, :<=, 160
    assert_equal 5, search.search(query: "Budget detail", limit: 20)[:result_count]

    local_huge = search.read_chat(chat_id: huge_chat.id)
    assert_equal 1, local_huge[:turns].size
    assert_equal 1_600, local_huge[:turns].first[:content].length
    assert local_huge[:turns].first[:content].end_with?("...")

    # Check local turn cap (default 4, max 8)
    multi = chats.first
    9.times { |k| add_turn(multi, :user, "Short turn #{k}", at: Time.current - (20 - k).minutes) }
    assert_equal 4, search.read_chat(chat_id: multi.id)[:turns].size
    assert_equal 8, search.read_chat(chat_id: multi.id, limit: 20)[:turns].size
  end

  private
    def create_chat(user, title:, created_at:)
      user.chats.create!(title: title, created_at: created_at, updated_at: created_at)
    end

    def add_turn(chat, role, content, at:, status: :complete, debug: false, reasoning: false)
      klass = role == :user ? UserMessage : AssistantMessage
      klass.create!(
        chat: chat,
        content: content,
        ai_model: "gpt-4.1",
        status: status,
        debug: debug,
        reasoning: reasoning,
        created_at: at,
        updated_at: at
      )
    end
end

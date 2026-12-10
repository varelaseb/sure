require "test_helper"
require Rails.root.join("test/support/web_push_test_helper")

# docs/specs/budget-rebuild.spec.html#acceptance
class BudgetProposalTest < ActiveJob::TestCase
  include EntriesTestHelper
  include WebPushTestHelper

  # Five days before January 2027's budget period starts.
  DRAFT_DAY = Date.new(2026, 12, 27)
  JANUARY = Date.new(2027, 1, 1)
  NO_CHOICES = { set_aside: [], count: [], cut_order: [] }.freeze

  setup do
    travel_to Time.utc(DRAFT_DAY.year, DRAFT_DAY.month, DRAFT_DAY.day, 12)
    @user = users(:family_admin)
    @family = @user.family
    @checking = accounts(:depository)
    Entry.where(account: @family.accounts).destroy_all
    Goal.where(family: @family).update_all(state: "archived")
    @groceries = category("Groceries")
    @dining = category("Dining")
    @travel = category("Travel")
    use_ai_routes
  end

  test "five days before the month, a chat named for it holds each category's usual spending and proposed amount, and the totals" do
    twelve_months
    income(3750)
    bill("Rent", 2310)
    stub_ai(:budget_proposal, returns: NO_CHOICES)

    chat = draft!.chat
    assert_equal "January budget", chat.title
    assert_equal @user, chat.user
    message = chat.messages.sole
    assert_equal "assistant", message.role
    [ "| Category | Usually | January |", "| Groceries | $640 | $640 |", "| Dining | $420 | $420 |", "| Travel | $90 | $90 |",
      "| Bills | $2,310 | $2,310 |", "| **Budgeted spending** | | **$3,460** |", "| **Expected income** | | **$3,750** |",
      "Here is January, from your last twelve months. Nothing changes until you say yes.", "Say yes to set January's budget" ].each { |text| assert_includes message.content, text }
  end

  test "the Budget proposal notification goes on its own when drafted, naming the month, with no amount" do
    subscription = phone
    twelve_months
    income(3750)
    stub_ai(:budget_proposal, returns: NO_CHOICES)

    proposal = draft!
    assert_equal [ subscription.id ], proposal.push_deliveries.map(&:subscription_id)
    assert_empty DailyNotification.where(user: @user)
    payload = proposal.payload
    assert_equal "Budget proposal", payload[:title]
    assert_includes payload[:body], "January"
    assert_no_match(/\d|\$/, payload.slice(:title, :body).to_json)
  end

  test "pressing the Budget proposal notification opens the chat holding the proposal" do
    phone
    twelve_months
    stub_ai(:budget_proposal, returns: NO_CHOICES)

    proposal = draft!
    assert_equal "/chats/#{proposal.chat_id}", proposal.payload[:data][:path]
  end

  test "a proposal not answered leaves next month's budget as it was" do
    twelve_months
    income(3750)
    budget = january_budget(@groceries => 500)
    stub_ai(:budget_proposal, returns: NO_CHOICES)

    draft!
    assert_equal 500, budget.reload.budget_categories.find_by!(category: @groceries).budgeted_spending
    assert_equal 500, budget.budgeted_spending
  end

  %i[generic anthropic native_openai].each do |provider|
    test "a yes in the proposal's chat sets each category and the totals to the proposal, on #{provider}" do
      twelve_months
      income(3750)
      bill("Rent", 2310, category: @groceries)
      stub_ai(:budget_proposal, returns: NO_CHOICES)
      proposal = draft!

      calls = answer(proposal, "yes", provider:, call: [ "update_budget", proposal.opening_call.function_result["update_budget"] ])
      assert_equal [ "update_budget" ], calls.map(&:function_name)
      budget = Budget.find_existing(@family, start_date: JANUARY, user: @user)
      assert_equal 640 + 2310, budget.budget_categories.find_by!(category: @groceries).budgeted_spending
      assert_equal 420, budget.budget_categories.find_by!(category: @dining).budgeted_spending
      assert_equal 90, budget.budget_categories.find_by!(category: @travel).budgeted_spending
      assert_equal 3460, budget.budgeted_spending
      assert_equal 3750, budget.expected_income
    end

    test "a change asked in the proposal's chat shows the new amount and changes no budget, on #{provider}" do
      twelve_months
      income(3750)
      budget = january_budget(@dining => 400)
      stub_ai(:budget_proposal, returns: NO_CHOICES)
      proposal = draft!

      calls = answer(proposal, "make Dining 300", provider:,
        call: [ "get_budget_proposal", { month: "2027-01", amounts: [ { category: "Dining", amount: 300 } ] } ])
      result = calls.sole.function_result.deep_symbolize_keys
      assert_equal 300, line(result, "Dining")[:proposed]
      assert_equal 420, line(result, "Dining")[:usually]
      assert_equal 300, result.dig(:update_budget, :categories).find { _1[:category] == "Dining" }[:amount]
      assert_equal 400, budget.reload.budget_categories.find_by!(category: @dining).budgeted_spending
    end
  end

  test "the draft reads the pace records and the notifications sent in the months it reads" do
    twelve_months
    august = @family.budgets.create!(start_date: Date.new(2026, 8, 1), end_date: Date.new(2026, 8, 31),
      budgeted_spending: 600, expected_income: 3750, currency: "USD")
    PaceVerdict.create!(family_id: @family.id, budget: august, category: @dining, week_start_date: Date.new(2026, 8, 17),
      verdict: "slow_down", behind: 80, weeks_behind: 2, currency: "USD")
    2.times do |day|
      @user.daily_notifications.create!(sent_on: Date.new(2026, 8, 18 + day), time_zone: "UTC", kind: "off_pace",
        item: { "kind" => "off_pace", "verdict" => "ease_off", "weeks_behind" => 1, "path" => "/" }, delivered_at: Time.current)
    end
    requests = stub_ai(:budget_proposal, returns: NO_CHOICES)

    draft!
    pace = { month: "2026-08", changes: [ { category: "Dining", week_starting: "2026-08-17", verdict: "slow_down", weeks_behind: 2 } ] }
    told = { month: "2026-08", told: { "Off pace: Ease off" => 2 } }
    assert_includes requests.sole.input, pace.to_json
    assert_includes requests.sole.input, [ told ].to_json
    result = Assistant::Function::GetBudgetProposal.new(@user).call({})
    assert_includes result[:pace_records].to_json, pace.to_json
    assert_equal [ told ].to_json, result[:notifications_sent].to_json
  end

  test "the draft counts only the notifications delivered" do
    twelve_months
    [ Time.current, nil ].each_with_index do |delivered_at, day|
      @user.daily_notifications.create!(sent_on: Date.new(2026, 8, 18 + day), time_zone: "UTC", kind: "off_pace",
        item: { "kind" => "off_pace", "verdict" => "ease_off", "weeks_behind" => 1, "path" => "/" }, delivered_at: delivered_at)
    end
    stub_ai(:budget_proposal, returns: NO_CHOICES)

    draft!
    told = { month: "2026-08", told: { "Off pace: Ease off" => 1 } }
    assert_equal [ told ].to_json, Assistant::Function::GetBudgetProposal.new(@user).call({})[:notifications_sent].to_json
  end

  test "the Budget proposal notification goes only while the owner has preview features on" do
    phone
    twelve_months
    stub_ai(:budget_proposal, returns: NO_CHOICES)

    delivery = draft!.push_deliveries.sole
    assert delivery.eligible?
    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => false))
    assert_not delivery.reload.eligible?
  end

  test "a travel month several times the others is set aside, and Travel is proposed near its usual" do
    twelve_months(travel_in_august: 1500)
    income(3750)
    requests = stub_ai(:budget_proposal, returns: {
      set_aside: [ { month: "2026-08", category: "Travel", reason: "the Bogotá trip" } ], count: [], cut_order: []
    })

    content = draft!.chat.messages.sole.content
    assert_includes content, "Set aside: August for Travel (the Bogotá trip)."
    assert_includes content, "| Travel | $90 | $90 |"
    assert_includes requests.sole.schema.dig(:properties, :set_aside, :items, :properties, :month, :enum), "2026-08"
    assert_includes requests.sole.input, '"bursts":["2026-08"]'
  end

  test "Sure sets a burst aside in its own words when the assistant gives no reason" do
    twelve_months(travel_in_august: 1500)
    result = propose

    assert_equal [ { month: "2026-08", category: "Travel", reason: "far above its other months" } ], result[:set_aside]
    assert_equal 90, line(result, "Travel")[:proposed]
  end

  test "a month the owner says was normal is counted, and named no longer" do
    twelve_months(travel_in_august: 1500)
    result = propose(count: [ { "month" => "2026-08", "category" => "Travel" } ])

    assert_empty result[:set_aside]
    assert_equal ((90 * 11 + 1500) / 12.0).round, line(result, "Travel")[:proposed]
  end

  test "bills and usual spending within the declared income fit with no cut" do
    twelve_months
    income(3750)
    bill("Rent", 2310)
    result = propose

    assert_operator result[:budgeted_spending], :<=, result[:expected_income]
    assert_empty result[:cuts]
    assert_equal 290, result.dig(:left_for_first_goal, :amount)
  end

  test "over the declared income, the Strategy's first cut goes first, below his usual, and every bill stays in full" do
    twelve_months(varying: true)
    income(3250)
    bill("Rent", 2310)
    Assistant::Memory.new(@user).update(strategy: "Eating out is the first thing to cut.")
    requests = stub_ai(:budget_proposal, returns: { set_aside: [], count: [], cut_order: [ { category: "Dining" } ] })

    proposal = draft!
    result = proposal.chat.messages.sole.tool_calls.sole.function_result.deep_symbolize_keys
    assert_equal [ { category: "Dining", below_usual_by: 120.0 }, { category: "Groceries", below_usual_by: 90.0 } ], result[:cuts]
    assert_equal 2310, result[:bills_total]
    assert_equal 3250, result[:budgeted_spending]
    assert_includes proposal.chat.messages.sole.content, "I cut Dining by $120 first, as your strategy says, then Groceries by $90."
    assert_includes requests.sole.input, "Eating out is the first thing to cut."
  end

  test "a month that cannot fit says by how much it is short" do
    twelve_months(varying: true)
    income(2500)
    bill("Rent", 2310)
    result = propose

    assert_equal 2310, result[:bills_total]
    assert_equal 3460 - 220 - 2500, result[:short_by]
  end

  test "with two months of spending no proposal is drafted" do
    [ 10, 11 ].each { |month| spend(@groceries, 640, Date.new(2026, month, 1)) }
    requests = stub_ai(:budget_proposal, returns: NO_CHOICES)

    BudgetProposal.draft_due!(@family)
    perform_enqueued_jobs(only: Ai::GenerationJob)
    assert_empty BudgetProposal.where(family: @family)
    assert_empty @user.chats.where(title: "January budget")
    assert_empty requests
  end

  test "asked in a chat to rebuild next month, the assistant gives each category's usual and proposed amounts and changes nothing" do
    twelve_months
    income(3750)
    result = propose

    assert_equal %w[Dining Groceries Travel], result[:categories].map { _1[:category] }
    assert_equal({ category: "Groceries", usually: 640.0, proposed: 640.0 }, line(result, "Groceries").slice(:category, :usually, :proposed))
    assert_nil Budget.find_existing(@family, start_date: JANUARY, user: @user)
    assert_includes Assistant.function_classes(@user), Assistant::Function::GetBudgetProposal
  end

  test "one proposal a month: a second run drafts no second" do
    twelve_months
    requests = stub_ai(:budget_proposal, returns: NO_CHOICES)

    draft!
    BudgetProposal.draft_due!(@family)
    perform_enqueued_jobs(only: Ai::GenerationJob)
    assert_equal 1, BudgetProposal.where(family: @family).count
    assert_equal 1, requests.size
  end

  test "when the assistant cannot draft, nothing is sent and the next day tries again" do
    phone
    twelve_months
    stub_ai(:budget_proposal, raises: Ai::Error::InvalidOutput.new("unusable"))

    BudgetProposal.draft_due!(@family)
    perform_enqueued_jobs(only: Ai::GenerationJob)
    assert_empty BudgetProposal.where(family: @family)
    assert_empty @user.chats.where(title: "January budget")
    assert_empty PushDelivery.where.not(budget_proposal_id: nil)

    travel 1.day
    stub_ai(:budget_proposal, returns: NO_CHOICES)
    assert draft!.chat
  end

  test "no proposal before five days ahead or once the month started" do
    twelve_months
    assert_nil BudgetProposal.due_start_date(@family, DRAFT_DAY - 1)
    assert_equal JANUARY, BudgetProposal.due_start_date(@family, DRAFT_DAY)
    assert_equal JANUARY, BudgetProposal.due_start_date(@family, Date.new(2026, 12, 31))
    assert_nil BudgetProposal.due_start_date(@family, JANUARY)
    assert_equal Date.new(2027, 2, 1), BudgetProposal.due_start_date(@family, Date.new(2027, 1, 27))
  end

  private
    def category(name)
      @family.categories.create!(name: name, color: "#202020", lucide_icon: "circle")
    end

    def spend(category, amount, month_start)
      create_transaction(account: @checking, category: category, amount: amount, date: month_start + 9)
    end

    # January through December 2026. Varying months keep the same usual: Dining between 300
    # and 540, Groceries between 540 and 740.
    def twelve_months(travel_in_august: 90, varying: false)
      (1..12).each do |month|
        start = Date.new(2026, month, 1)
        spend(@groceries, varying ? (month.odd? ? 540 : 740) : 640, start)
        spend(@dining, varying ? (month.odd? ? 300 : 540) : 420, start)
        spend(@travel, month == 8 ? travel_in_august : 90, start)
      end
    end

    def income(amount)
      series = @family.recurring_transactions.create!(
        name: "Salary", account: @checking, amount: -amount, currency: "USD", bill_type: "income",
        expected_day_of_month: 15, last_occurrence_date: Date.new(2026, 12, 15), next_expected_date: Date.new(2027, 1, 15),
        status: "active", manual: true
      )
      occur(series, Date.new(2027, 1, 15))
    end

    def bill(name, amount, category: nil)
      series = @family.recurring_transactions.create!(
        name: name, account: @checking, amount: amount, currency: "USD", category: category,
        expected_day_of_month: 1, last_occurrence_date: Date.new(2026, 12, 1), next_expected_date: JANUARY,
        status: "active", manual: true
      )
      occur(series, JANUARY)
    end

    def occur(series, due)
      series.recurring_occurrences.delete_all
      series.recurring_occurrences.create!(family: @family, original_due_on: due, due_on: due, currency: "USD")
    end

    def phone
      enable_web_push_preview(@user)
      WebPush::Client.stubs(:configured?).returns(true)
      register_web_push(user: @user)
    end

    def january_budget(lines)
      budget = @family.budgets.create!(start_date: JANUARY, end_date: JANUARY.end_of_month,
        budgeted_spending: lines.values.sum, expected_income: 1000, currency: "USD")
      lines.each { |category, amount| budget.budget_categories.create!(category: category, budgeted_spending: amount, currency: "USD") }
      budget
    end

    def draft!
      BudgetProposal.draft_due!(@family)
      perform_enqueued_jobs(only: Ai::GenerationJob)
      proposal = BudgetProposal.find_by!(family: @family, start_date: JANUARY)
      assert proposal.drafted?
      proposal
    end

    def propose(**params)
      result = Assistant::Function::GetBudgetProposal.new(@user).call(params.deep_stringify_keys)
      result.deep_symbolize_keys
    end

    def line(result, name)
      result[:categories].find { _1[:category] == name }
    end

    # The owner's words in the proposal's chat, answered by the assistant on `provider`, whose
    # model makes `call` only when its request carries the proposal. The calls it made.
    def answer(proposal, words, provider:, call:)
      message = proposal.chat.messages.create!(type: "UserMessage", content: words, ai_model: "test-model")
      model = ProposalReadingModel.new(proposal.opening_call.function_result["update_budget"].to_json, call)
      responder = Assistant::Responder.new(
        message:, model: "test-model", instructions: Assistant.config_for(proposal.chat)[:instructions],
        function_tool_caller: Assistant::FunctionToolCaller.new(Assistant.function_classes(@user).map { _1.new(@user) }),
        llm: model.provider(provider)
      )
      calls = []
      responder.on(:response) { |data| calls.concat(Array(data[:function_tool_calls])) }
      responder.respond(previous_response_id: proposal.chat.reload.latest_assistant_response_id)
      calls
    end

    # A model behind each provider's own client: its first answer makes the call when anything it
    # was sent holds the proposal, else asks which budget; after a tool round it answers in words.
    class ProposalReadingModel
      def initialize(proposal, call)
        @proposal, @call = proposal, call
        @requests = 0
      end

      def provider(kind)
        model = self
        case kind
        when :generic
          client = Object.new
          client.define_singleton_method(:chat) { |parameters:| model.generic(parameters) }
          Provider::Openai.new("test-token", uri_base: "https://proxy.example.com/v1", model: "test-model").tap { _1.stubs(:client).returns(client) }
        when :native_openai
          responses = Object.new
          responses.define_singleton_method(:create) { |parameters:| model.native(parameters) }
          client = Object.new
          client.define_singleton_method(:responses) { responses }
          Provider::Openai.new("test-token").tap { _1.stubs(:client).returns(client) }
        when :anthropic
          messages = Object.new
          messages.define_singleton_method(:stream) { |**params| model.anthropic(params) }
          client = Object.new
          client.define_singleton_method(:messages) { messages }
          Provider::Anthropic.new("test-token").tap { _1.instance_variable_set(:@client, client) }
        end
      end

      def generic(params)
        name, arguments = reply(params)
        message = name ? { "content" => nil, "tool_calls" => [ { "id" => "call_1", "type" => "function", "function" => { "name" => name, "arguments" => arguments.to_json } } ] } : { "content" => arguments }
        { "id" => "chatcmpl_#{@requests}", "model" => "test-model", "choices" => [ { "message" => message } ], "usage" => { "total_tokens" => 1 } }
      end

      def native(params)
        name, arguments = reply(params.except(:stream))
        output = name ? { "type" => "function_call", "id" => "fc_1", "call_id" => "call_1", "name" => name, "arguments" => arguments.to_json } :
          { "type" => "message", "id" => "msg_#{@requests}", "content" => [ { "type" => "output_text", "text" => arguments } ] }
        response = { "id" => "resp_#{@requests}", "model" => "test-model", "output" => [ output ], "usage" => { "total_tokens" => 1 } }
        params[:stream].call({ "type" => "response.completed", "response" => response })
        nil
      end

      def anthropic(params)
        name, arguments = reply(params)
        block = name ? OpenStruct.new(type: :tool_use, id: "toolu_1", name:, input: arguments.deep_stringify_keys) : OpenStruct.new(type: :text, text: arguments)
        message = OpenStruct.new(id: "msg_#{@requests}", model: "test-model", content: [ block ], usage: OpenStruct.new(input_tokens: 1, output_tokens: 1))
        stream = Object.new
        stream.define_singleton_method(:each) { |&_block| nil }
        stream.define_singleton_method(:accumulated_message) { message }
        stream
      end

      private
        def reply(params)
          @requests += 1
          return [ nil, "Done." ] if @requests > 1

          strings(params).any? { _1.include?(@proposal) } ? @call : [ nil, "Which budget do you mean?" ]
        end

        def strings(value)
          case value
          when String then [ value ]
          when Hash then value.values.flat_map { strings(_1) }
          when Array then value.flat_map { strings(_1) }
          else []
          end
        end
    end
end

require "test_helper"

# Categorization on a decision model: the question Jev is asked, what comes back, and the
# generation's loop switching class on a `judge` route.
class Ai::Judgements::CategorizeTransactionTest < ActiveSupport::TestCase
  ai_capsule!
  TRANSACTIONS = [
    { id: "txn_1", amount: 4.5, classification: "expense", description: "STARBUCKS 1234", merchant: nil },
    { id: "txn_2", amount: 2500, classification: "income", description: "ACME PAYROLL", merchant: "Acme" }
  ].freeze
  CATEGORIES = [
    { id: "cat_food", name: "Food", is_subcategory: false, parent_id: nil },
    { id: "cat_coffee", name: "Coffee Shops", is_subcategory: true, parent_id: "cat_food" },
    { id: "cat_salary", name: "Salary", is_subcategory: false, parent_id: nil }
  ].freeze

  setup do
    @family = families(:dylan_family)
    use_ai_routes(categorize: %w[jev/jev-latest])
  end

  def generation(transactions = TRANSACTIONS, categories = CATEGORIES)
    Ai::Generations::CategorizeTransactions.new(transactions:, categories:, family: @family)
  end

  test "asks one Choice question over the family's categories, with hierarchy hints and an opt-out" do
    requests = stub_ai(:categorize) { |request| request.states.keys.index_with { { category: "Salary" } } }

    generation.call

    request = requests.first
    assert_instance_of Ai::Transport::Base::JudgeRequest, request
    question = request.questions.fetch(:category)
    assert_equal :choice, question[:type]
    assert_equal Ai::Judgements::CategorizeTransaction::INSTRUCTIONS, question[:instructions]
    assert_equal({ "Food" => "Food", "Coffee Shops" => "Subcategory of Food", "Salary" => "Salary",
                   "__uncategorized__" => "No listed category is a reasonable fit" }, question[:options])
    assert_equal [ :category ], request.questions.keys, "business is judged only knowing the account"
  end

  test "a decimal amount is sent as a number" do
    requests = stub_ai(:categorize) { |request| request.states.keys.index_with { { category: "Salary" } } }

    generation([ TRANSACTIONS.first.merge(amount: BigDecimal("4.50")) ]).call

    assert_equal 4.5, requests.first.states.fetch("txn_1")[:amount]
    assert_kind_of Float, requests.first.states.fetch("txn_1")[:amount]
  end

  # The family's threshold is compared with this in 0..1; an out-of-range value would clear any
  # threshold, and an answer would be applied and locked.
  test "a confidence outside 0..1 is clamped" do
    stub_ai(:categorize) { { "txn_1" => { category: [ "Salary", 1.5 ] }, "txn_2" => { category: [ "Salary", -0.2 ] } } }

    assert_equal [ 1.0, 0.0 ], generation.call.value[:categorizations].map { _1[:confidence] }
  end

  test "asks business against personal with the account in the state, and answers it with its confidence" do
    on_account = TRANSACTIONS.map { _1.merge(account: "Everyday chequing", account_type: "Depository") }
    requests = stub_ai(:categorize) do
      { "txn_1" => { category: [ "Coffee Shops", 0.9 ], business: [ "business", 0.8 ] }, "txn_2" => { category: [ "Salary", 0.9 ] } }
    end

    value = generation(on_account).call.value

    request = requests.first
    assert_equal Ai::Judgements::CategorizeTransaction::BUSINESS_OPTIONS, request.questions.fetch(:business)[:options]
    assert_equal({ account: "Everyday chequing", account_type: "Depository" }, request.states.fetch("txn_1").slice(:account, :account_type))
    assert_equal [ [ true, 0.8 ], [ nil, nil ] ], value[:categorizations].map { _1.values_at(:business, :business_confidence) }
  end

  test "failover from a judge model to an LLM switches class, in the same shape" do
    use_ai_routes(categorize: %w[jev/jev-latest openai/gpt-4.1-mini])

    requests = stub_ai(:categorize) do |request|
      raise Ai::Error::Upstream, "jev is down" if request.is_a?(Ai::Transport::Base::JudgeRequest)

      { categorizations: [ { transaction_id: "txn_1", category_name: "Coffee Shops" }, { transaction_id: "txn_2", category_name: "Salary" } ] }
    end

    result = generation.call

    assert_equal [ Ai::Transport::Base::JudgeRequest, Ai::Transport::Base::Request ], requests.map(&:class)
    assert_equal "openai", result.route.endpoint.name
    assert_equal %w[Coffee\ Shops Salary], result.value[:categorizations].map { _1[:category_name] }
  end
end

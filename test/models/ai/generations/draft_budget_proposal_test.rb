require "test_helper"

class Ai::Generations::DraftBudgetProposalTest < ActiveSupport::TestCase
  setup do
    @generation = Ai::Generations::DraftBudgetProposal.new(
      month: "2027-01",
      categories: [ { category: "Travel", months: { "2026-07" => 90, "2026-08" => 1500 }, bursts: [ "2026-08" ] } ],
      pace: [ { month: "2026-08", changes: [ { category: "Travel", week_starting: "2026-08-17", verdict: "slow_down", weeks_behind: 2 } ] } ],
      notifications: [ { month: "2026-08", told: { "Travel is behind" => 3 } } ],
      strategy: "Eating out is the first thing to cut.", other: "August was the Bogotá trip.",
      family: nil, user: nil
    )
  end

  test "answers only with the months and categories it was given" do
    item = @generation.schema.dig(:properties, :set_aside, :items, :properties)
    assert_equal %w[2026-07 2026-08], item.dig(:month, :enum)
    assert_equal [ "Travel", "" ], item.dig(:category, :enum)
    assert_equal [ "Travel" ], @generation.schema.dig(:properties, :cut_order, :items, :properties, :category, :enum)
  end

  test "the prompt carries the spending, its bursts, its pace records, the notifications sent, and the memory" do
    route = Ai::Route.new(feature: :budget_proposal, model: AiTestHelper.test_config.models.first, prompt: "budget_proposal")
    prompt = Ai::Prompt.for(:budget_proposal, default: "budget_proposal", route:, family: nil, locale: nil, locals: @generation.prompt_locals)

    [ "MONTH TO BUDGET: 2027-01", '"2026-08":1500', '"bursts":["2026-08"]', "Eating out is the first thing to cut.",
      "August was the Bogotá trip.",
      '"verdict":"slow_down","weeks_behind":2', '"Travel is behind":3' ].each { |text| assert_includes prompt.input, text }
    assert_includes prompt.instructions, "A trip or a move is not the new"
  end
end

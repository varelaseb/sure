# frozen_string_literal: true

require "test_helper"

# DS::ValuePair is the one part that draws a converted figure's two values
# (docs/specs/currency-conversion.spec.html#primary-look). A view, component
# or helper that reads a figure at a picked value, or the pair's words, is
# drawing a pair of its own.
class ValuePairTest < ActiveSupport::TestCase
  GLOBS = %w[app/views/**/*.erb app/components/**/*.{rb,erb} app/helpers/**/*.rb].freeze
  PART = "app/components/DS/value_pair.rb"

  HAND_ROLLED = [
    /\w_at\(\s*:?["']?(?:market|conservative)\b/,
    /\w_money_at\(/,
    /converted_balance_at\(/,
    /(?:\[|fetch\()\s*:(?:market|conservative)\b/,
    /ds\.value_pair\./
  ].freeze

  test "only DS::ValuePair draws a converted figure's two values" do
    assert_empty hand_rolled_pairs, <<~MESSAGE
      Render DS::ValuePair with the figure's values (docs/llm-guides/design-system.md#converted-figures):
      #{hand_rolled_pairs.join("\n")}
    MESSAGE
  end

  test "the check catches a hand-rolled pair" do
    [
      %(<%= group.total_money_at(:market).format %> market),
      %(<%= account.balance_at(:conservative) %>),
      %(<%= totals[:market].format %>),
      %(<%= t("ds.value_pair.other.market", amount: amount) %>)
    ].each do |line|
      assert HAND_ROLLED.any? { |pattern| line.match?(pattern) }, "missed: #{line}"
    end
  end

  private
    def hand_rolled_pairs
      @hand_rolled_pairs ||= Dir.glob(GLOBS.map { |glob| Rails.root.join(glob).to_s }).sort.flat_map do |path|
        relative = Pathname.new(path).relative_path_from(Rails.root).to_s
        next [] if relative == PART

        File.readlines(path).each.with_index(1).filter_map do |line, number|
          "#{relative}:#{number}: #{line.strip}" if HAND_ROLLED.any? { |pattern| line.match?(pattern) }
        end
      end
    end
end

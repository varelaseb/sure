# Categorizes each transaction with a decision model: one Choice question over the family's
# categories and one on business against personal, one request per transaction.
class Ai::Judgements::CategorizeTransaction < Ai::Judgement
  feature :categorize

  # A Choice always returns one of its options, so without an explicit opt-out the model would
  # have to guess on a transaction that fits nothing. It comes back as no category.
  UNCATEGORIZED = "__uncategorized__".freeze
  INSTRUCTIONS = "Which spending category best fits this bank transaction? " \
                 "Pick `#{UNCATEGORIZED}` only if no category is a reasonable fit.".freeze
  BUSINESS_INSTRUCTIONS = "Is this bank transaction business spending or income, or personal? " \
                          "Weigh the account it is on, but a plainly business purchase on a personal account is business.".freeze
  BUSINESS_OPTIONS = { "business" => "Spending or income of a business the person runs",
                       "personal" => "The person's own or household spending or income" }.freeze
  # Jev's documented limit on a Choice's options, the opt-out included.
  MAX_OPTIONS = 255

  # The same arguments as Ai::Generations::CategorizeTransactions.
  def initialize(transactions:, categories:, family:)
    super(family:)
    @transactions, @categories = transactions, categories
  end

  # Business against personal is judged knowing the account, so it's asked only when every
  # transaction carries one (Family::AutoCategorizer's do; an eval's don't).
  def questions
    category = { category: { type: :choice, instructions: INSTRUCTIONS, options: } }
    return category unless @transactions.all? { _1[:account] }

    category.merge(business: { type: :choice, instructions: BUSINESS_INSTRUCTIONS, options: BUSINESS_OPTIONS })
  end

  def states = @transactions.to_h { [ _1[:id].to_s, state_for(_1) ] }

  # Each answered transaction's category name (nil for the opt-out), the confidence clamped to
  # 0..1 (the threshold it's compared with is, and an out-of-range value would clear every
  # threshold), and the full distribution; then business or personal with its own confidence, nil
  # when that answer is missing. A transaction whose category answer was malformed is left out.
  def value_from(answers)
    categorizations = @transactions.filter_map do |transaction|
      choice = answers[transaction[:id].to_s]&.dig(:category)
      next unless choice

      business = answers[transaction[:id].to_s][:business]
      { transaction_id: transaction[:id], category_name: (choice.choice unless choice.choice == UNCATEGORIZED),
        confidence: choice.confidence.to_f.clamp(0.0, 1.0), probabilities: choice.probabilities,
        business: (business.choice == "business" if business), business_confidence: business&.confidence&.to_f&.clamp(0.0, 1.0) }
    end
    { categorizations: }
  end

  private
    # Every option has a description, as OpenRouter's decisions gateway refuses a null one: a
    # subcategory names its parent, and a top-level category its own name.
    def options
      if @categories.size >= MAX_OPTIONS
        raise Ai::Error::Refused, "too many categories for one Choice question: at most #{MAX_OPTIONS - 1} plus the opt-out"
      end

      by_id = @categories.index_by { _1[:id].to_s }
      @categories.each_with_object({}) do |category, options|
        parent = by_id[category[:parent_id].to_s]
        options[category[:name].to_s] = parent ? "Subcategory of #{parent[:name]}" : category[:name].to_s
      end.merge(UNCATEGORIZED => "No listed category is a reasonable fit")
    end

    # RubyLLM's judge takes only JSON values, and an entry's amount is a BigDecimal.
    def state_for(transaction)
      transaction.slice(:description, :classification, :merchant, :hint, :account, :account_type)
                 .merge(amount: transaction[:amount]&.to_f).compact
    end
end

# Fills in the category of a family's uncategorized transactions with AI, after rules and Bayes,
# and never over an answer that's locked. The requester of :categorize: Ai::GenerationJob runs it
# one batch at a time.
#
# Ai::Generations::CategorizeTransactions answers on an LLM, and its judgement
# (Ai::Judgements::CategorizeTransaction) on Jev, in one shape. Answers from a model with
# `calibrated_confidence` (TypeSafe's Jev, directly or through OpenRouter) can be withheld by the
# family's threshold; the others always apply. The same answer tags business spending and
# material ambiguities (tag_judgement). Shadow runs are the generation's own (Ai::ShadowJob).
class Family::AutoCategorizer
  include Ai::Requester
  include RuleRun::AiProgress
  ai_feature :categorize

  Error = Class.new(StandardError)

  # The family tags the AI judgement adds (data-ingest spec #ext-business, #ext-review), each
  # created the first time it is needed.
  BUSINESS_TAG = "Business".freeze
  REVIEW_TAG = "Needs review".freeze

  # The AI is unsure of a judgement it gives a confidence under this, and of a category it leaves
  # blank. It matches the prompts' "only match a category if 60%+ confident". A judgement given
  # with no confidence (an older prompt override) counts as sure.
  UNSURE_BELOW = 0.6

  # From this absolute amount, in the transaction's currency, an unsure answer needs review.
  # Roughly 500 USD each. Another currency takes the USD amount at the latest stored rate, and
  # without one is never material.
  MATERIAL_AMOUNTS = { "USD" => 500, "CAD" => 700, "EUR" => 450, "GBP" => 400, "MXN" => 9_000, "COP" => 2_000_000 }.freeze

  def ai_generation
    ids = matching_transaction_ids
    @cached_ids = cached_transaction_ids
    @blocked_ids = protected_transaction_ids - @cached_ids
    log_cache_usage(@cached_ids) if @cached_ids.any?
    log_blocked_transactions(@blocked_ids) if @blocked_ids.any?

    if ids.empty?
      Rails.logger.info("No transactions to auto-categorize for family #{family.id}")
      return
    end
    Rails.logger.info("Auto-categorizing #{ids.size} transactions for family #{family.id}")

    if categories_input.empty?
      log_no_categories
      raise Error, "No categories available for auto-categorization"
    end

    log_jev_fallback
    transactions = scope_for(ids).preload(:merchant, entry: :account).in_order_of(:id, ids)
    Ai::Generations::CategorizeTransactions.new(transactions: transactions_input(transactions), categories: categories_input, family:)
  end

  def apply_ai(result)
    decisions = result.value[:categorizations]
    modified_count = 0
    categorized_transaction_ids = []
    withheld = []

    # One transaction with the progress update: a deadlock rolls the batch back, so its retry
    # counts every change it makes.
    ActiveRecord::Base.transaction do
      live_category_ids = locked_category_ids(decisions)
      # Locked until the batch commits, so a user's edit lands before the lock check or after the batch.
      scope_for(decided(decisions.map { _1[:transaction_id] })).preload(:merchant, :tags, :data_enrichments, :entry).lock.each do |transaction|
        decision = decisions.find { _1[:transaction_id] == transaction.id }
        next unless decision

        # A category named but deleted since is skipped whole; a blank one is the AI unsure.
        category_id = categories_input.find { |c| c[:name] == decision[:category_name] }&.dig(:id)
        next if decision[:category_name] && !live_category_ids.include?(category_id)

        was_modified = false
        below_threshold = category_id && withhold?(decision, result.route_for(transaction.id))
        material = material?(transaction.entry)
        # Withheld rather than applied: the transaction is left unlocked and still enrichable, so a
        # later run (or a better model) can try again. Applying a coin-flip guess and locking it
        # would be worse than leaving it blank, because the lock stops anything else correcting it.
        # A material one keeps its best guess instead, as its Needs review tag puts it before the user.
        held = below_threshold && !material
        if held
          withheld << { transaction_id: transaction.id, category_name: decision[:category_name], confidence: decision[:confidence] }
        elsif category_id
          categorized_transaction_ids << transaction.id
          was_modified = transaction.enrich_attribute(:category_id, category_id, source: "ai")
          transaction.lock_attr!(:category_id)
        end

        tagged = tag_judgement(transaction, decision, review: material && (below_threshold || unsure?(decision)))
        modified_count += 1 if was_modified || tagged
      end

      report_batch(result, modified: modified_count)
    end

    DebugLogEntry.capture(
      category: "auto_categorization", level: "info", message: "AI categorization completed",
      source: self.class.name, family:, provider: result.route&.endpoint&.name,
      metadata: {
        requested_transaction_ids: transaction_ids - result.remaining_ids,
        categorized_transaction_ids:,
        cached_transaction_ids: @cached_ids,
        blocked_transaction_ids: @blocked_ids,
        modified_count:,
        confidence_threshold: family.effective_categorization_confidence_threshold,
        withheld_low_confidence: withheld
      }.compact
    )

    modified_count
  end

  # A shadow run's generation: these transactions as they are now. The primary's answer is
  # applied by then, so they're read without `scope_for`'s uncategorized and unlocked filters.
  def ai_shadow_generation
    transactions = family.transactions.where(id: transaction_ids).includes(:merchant, entry: :account)
    return if transactions.none? || categories_input.empty?

    Ai::Generations::CategorizeTransactions.new(transactions: transactions_input(transactions), categories: categories_input, family:)
  end

  def ai_failed(error)
    release_unhandled
    @rule_run&.fail_job!(error:, source: self.class.name, transaction_ids:)
    DebugLogEntry.capture(
      category: "auto_categorization", level: "error", message: "AI categorization failed",
      source: self.class.name, family:,
      metadata: { error_class: error.class.name, error_message: error.message.truncate(500), requested_transaction_ids: transaction_ids,
                  outstanding_count: @window&.outstanding }.compact
    )
  end

  private
    # With the account each is on, for the business or personal judgement.
    def transactions_input(transactions)
      super.zip(transactions).map do |input, transaction|
        account = transaction.entry.account
        input.merge(account: account.name, account_type: [ account.accountable_type&.underscore&.humanize, account.subtype ].compact.join(", "))
      end
    end

    def unsure?(decision)
      decision[:category_name].nil? || [ decision[:confidence], decision[:business_confidence] ].any? { !_1.nil? && _1.to_f < UNSURE_BELOW }
    end

    # Adds the Business tag on a business judgement, and the Needs review tag on a materially
    # ambiguous answer. Never on tags the user owns: locked tags are left alone, and a tag this AI
    # added before and someone has since removed is not added again. The AI's tag_ids enrichment
    # holds every tag it has added, never the user's, so a removal is remembered across runs.
    # Returns whether the tags changed.
    def tag_judgement(transaction, decision, review:)
      wanted = []
      wanted << BUSINESS_TAG if decision[:business]
      wanted << REVIEW_TAG if review
      return false if wanted.empty? || transaction.locked?(:tag_ids)

      current = transaction.tag_ids
      ai_added = Array(transaction.data_enrichments.find { _1.source == "ai" && _1.attribute_name == "tag_ids" }&.value)
      added = wanted.map { family_tag(_1).id } - current - (ai_added - current)
      return false if added.empty?
      return false unless transaction.enrich_attribute(:tag_ids, current + added, source: "ai")

      transaction.data_enrichments.find_by!(source: "ai", attribute_name: "tag_ids").update!(value: ai_added | added)
      true
    end

    def material?(entry)
      threshold = MATERIAL_AMOUNTS[entry.currency] || usd_threshold_in(entry.currency)
      threshold.present? && entry.amount.abs >= threshold
    end

    def usd_threshold_in(currency)
      rate = ExchangeRate.where(from_currency: "USD", to_currency: currency).order(date: :desc).pick(:rate)
      MATERIAL_AMOUNTS["USD"] * rate if rate
    end

    # Not memoized: a batch that rolls back takes a tag it created with it.
    def family_tag(name)
      family.tags.find_by(name:) || family.tags.create_or_find_by!(name:, color: Tag::COLORS.sample)
    end

    # The instance chose Jev, but the config left it out because RubyLLM can't reach its endpoint.
    # Without this the only symptom is categorization silently running on the LLM. The endpoint is
    # redacted, because a gateway URL can carry a key.
    def log_jev_fallback
      return unless Ai::LegacyEnvConfig.categorization_provider == "jev" && Ai::LegacyEnvConfig::Jev.configured?

      endpoint = Ai::LegacyEnvConfig::Jev.effective_endpoint
      reason = Ai::LegacyEnvConfig::Jev.unreachable_reason(endpoint)
      return unless reason

      DebugLogEntry.capture(
        category: "auto_categorization", level: "error", message: "Jev is misconfigured; falling back to the LLM provider",
        source: self.class.name, family:, provider: "jev",
        metadata: { endpoint: Ai::LegacyEnvConfig::Jev.endpoint_origin(endpoint), reason:,
                    detail: Ai::LegacyEnvConfig::Jev::UNSUPPORTED.fetch(reason) }
      )
    end

    def log_no_categories
      Rails.logger.error("Cannot auto-categorize transactions for family #{family.id}: no categories available")
      DebugLogEntry.capture(
        category: "auto_categorization", level: "error", message: "AI categorization failed: no categories available",
        source: self.class.name, family:, metadata: { requested_transaction_ids: transaction_ids }
      )
    end

    # Only answers from a model with calibrated confidence can be gated, and one that
    # arrives without a confidence is malformed, so it's withheld: nil becomes 0, below any
    # positive threshold.
    def withhold?(decision, route)
      threshold = family.effective_categorization_confidence_threshold
      threshold.positive? && route&.model&.capable?(:calibrated_confidence) && decision[:confidence].to_f < threshold
    end

    # The chosen categories that still exist, locked until the batch commits: the prompt's list was
    # read before the AI answered, and a category deleted since would fail the batch on the
    # foreign key.
    def locked_category_ids(decisions)
      names = decisions.filter_map { _1[:category_name] }
      ids = categories_input.select { names.include?(_1[:name]) }.map { _1[:id] }
      family.categories.where(id: ids).lock.pluck(:id)
    end

    def categories_input
      @categories_input ||= family.categories.map do |category|
        { id: category.id, name: category.name, is_subcategory: category.subcategory?, parent_id: category.parent_id }
      end
    end

    def cached_transaction_ids
      protected_transactions.where(Transaction.category_from_sql("ai")).pluck(:id)
    end

    def protected_transaction_ids = protected_transactions.pluck(:id)

    def protected_transactions
      family.transactions
            .where(id: transaction_ids)
            .where(Arel.sql("transactions.locked_attributes ? :attribute"), attribute: "category_id")
    end

    def log_cache_usage(cached_transaction_ids)
      DebugLogEntry.capture(
        category: "auto_categorization", level: "info", message: "AI categorization cache used",
        source: self.class.name, family:, metadata: { cached_transaction_ids: }
      )
    end

    def log_blocked_transactions(blocked_transaction_ids)
      DebugLogEntry.capture(
        category: "auto_categorization", level: "info", message: "AI categorization blocked by enrichment protection",
        source: self.class.name, family:, metadata: { blocked_transaction_ids: }
      )
    end

    # Excluded transactions are out of every report on purpose; a guessed
    # category on them is noise, so the LLM is never asked about them.
    # Plain transfers (funds_movement, cc_payment) carry no category
    # (Transaction::UNCATEGORIZED_EXCLUDED_KINDS), so they are left out too, as
    # Family#bayes_categorize_uncategorized leaves them out. Otherwise the AI
    # could put back a category Transaction.drop_stale_contribution_categories!
    # removed.
    # Callers `preload`, not `includes`: the entries condition would turn `includes` into
    # outer joins, and Postgres refuses the apply step's FOR UPDATE on those.
    def scope_for(ids)
      family.transactions.with_entry
                         .where(id: ids, category_id: nil, entries: { excluded: false })
                         .where.not(kind: Transaction::UNCATEGORIZED_EXCLUDED_KINDS)
                         .enrichable(:category_id)
    end
end

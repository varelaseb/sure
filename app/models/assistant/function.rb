class Assistant::Function
  class << self
    def name
      raise NotImplementedError, "Subclasses must implement the name class method"
    end

    def description
      raise NotImplementedError, "Subclasses must implement the description class method"
    end
  end

  # The AI feature (a key in Ai::Routes::MATRIX) a tool calls a model for, if any. A tool that
  # sets one is listed only while that feature is available, so chat and MCP clients never see a
  # tool that can't work by setup.
  class_attribute :ai_feature, instance_accessor: false

  # Whether a call is a change to the app's data. Each tool sets it. Only a
  # changing call's writes are logged (Assistant::ChangeLog); a read tool's own
  # writes, such as a budget it bootstraps or a rate it caches, are not changes.
  # Unset, a call is logged as a change is.
  class_attribute :changes_data, instance_accessor: false

  MAX_PAGE_SIZE = 100

  def initialize(user, chat: nil)
    @user = user
    @chat = chat
  end

  def call(params = {})
    raise NotImplementedError, "Subclasses must implement the call method"
  end

  # Failure result when this caller may not make the call, or nil when it may.
  # Ai::ToolJob rechecks it before a second caller joins a running job.
  def validation_error(params) = nil

  # Plain-words label shown while this tool step runs, naming what it acts on
  # as the user knows it. nil falls back to I18n.t("chats.working").
  def progress_label(_params = {}) = nil

  def name
    self.class.name
  end

  def description
    self.class.description
  end

  def params_schema
    build_schema
  end

  # (preferred) when in strict mode, the schema needs to include all properties in required array
  def strict_mode?
    true
  end

  def to_definition
    {
      name: name,
      description: description,
      params_schema: params_schema,
      strict: strict_mode?
    }
  end

  private
    attr_reader :user, :chat

    def build_schema(properties: {}, required: [])
      {
        type: "object",
        properties: prune_empty_enums(properties),
        required: required,
        additionalProperties: false
      }
    end

    # Enum values are built from user data (account names, tags, merchants, etc.)
    # and can be empty for a new family. An empty enum is invalid JSON Schema and
    # strict providers (e.g. xAI) reject the entire request, so drop the
    # constraint and fall back to a plain string.
    def prune_empty_enums(node)
      case node
      when Hash
        pruned = {}
        dropped_enum = false

        node.each do |key, value|
          # Enum members are literal values, not subschemas; keep them verbatim
          if key.to_sym == :enum && value.is_a?(Array)
            if value.empty?
              dropped_enum = true
            else
              pruned[key] = value
            end
            next
          end

          pruned[key] = prune_empty_enums(value)
        end

        if dropped_enum && !pruned.key?(:type) && !pruned.key?("type")
          pruned[:type] = "string"
        end

        pruned
      when Array
        node.map { |item| prune_empty_enums(item) }
      else
        node
      end
    end

    # Still used by update_tag, which identifies tags by name. Tag lists are
    # small; the large data-driven enums (accounts, categories, merchants)
    # are gone from schemas in favor of exact-name params.
    def family_tag_names
      @family_tag_names ||= family.tags.pluck(:name)
    end

    # Shared page-size clamp for paginated tools declaring a page_size param.
    def resolved_page_size(params)
      return self.class.default_page_size if params["page_size"].blank?

      params["page_size"].to_i.clamp(1, MAX_PAGE_SIZE)
    end

    # Pagy raises on zero, negative or non-numeric pages; normalize anything
    # invalid to the first page instead of failing the call.
    def resolved_page(params)
      page = params["page"].to_i
      page.positive? ? page : 1
    end

    def family
      user.family
    end

    def valid_uuid?(str)
      UuidFormat.valid?(str)
    end

    def progress_t(key = :progress, **interpolations)
      I18n.t("assistant.functions.#{name}.#{key}", **interpolations)
    end

    def progress_param(params, key)
      return nil unless params.is_a?(Hash)

      params.key?(key) ? params[key] : params[key.to_sym]
    end

    def progress_text(value)
      return nil unless value.is_a?(String)

      text = value.squish
      return nil if text.blank? || contains_uuid?(text) || text.include?("{") || text.include?("}")

      text
    end

    def progress_currency(value)
      text = progress_text(value)
      return nil unless text&.match?(/\A[A-Za-z]{3}\z/)

      text.upcase
    end

    def progress_string_list(value)
      return [] unless value.is_a?(Array)

      value.filter_map { |item| progress_text(item) }.uniq
    end

    def progress_month_label(value)
      text = progress_text(value)
      return nil unless text

      date = case text
      when /\A\d{4}-\d{2}\z/       then Date.strptime(text, "%Y-%m")
      when /\A[A-Za-z]{3}-\d{4}\z/ then Date.strptime(text, "%b-%Y")
      end
      return nil unless date

      I18n.l(date, format: "%B %Y")
    rescue ArgumentError
      nil
    end

    def contains_uuid?(str)
      str.match?(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
    end

    def lookup_account_name(id)
      return nil unless user&.family && valid_uuid?(id)

      user.accessible_accounts.where(id: id).pick(:name).presence
    end

    def lookup_single_account_name(ids)
      return nil unless ids.is_a?(Array) && ids.size == 1

      lookup_account_name(ids.first)
    end

    def lookup_category_name(id)
      return nil unless user&.family && valid_uuid?(id)

      family.categories.where(id: id).pick(:name).presence
    end

    def lookup_merchant_name(id)
      return nil unless user&.family && valid_uuid?(id)

      family.available_merchants_for(user).where(id: id).pick(:name).presence
    end

    def lookup_bill_name(id)
      return nil unless user&.family && valid_uuid?(id)

      family.recurring_transactions.accessible_by(user).find_by(id: id)&.display_name.presence
    end

    def lookup_goal_name(id)
      return nil unless user&.family && valid_uuid?(id)

      family.goals.where(id: id).pick(:name).presence
    end

    def lookup_transaction_name(id)
      return nil unless user&.family && valid_uuid?(id)

      family.transactions.joins(entry: :account)
        .merge(Account.accessible_by(user))
        .where(id: id)
        .pick("entries.name")
        .presence
    end

    def lookup_transfer_name(transfer_id: nil, transaction_id: nil)
      name = lookup_transaction_name(transaction_id)
      return name if name

      return nil unless user&.family && valid_uuid?(transfer_id)

      accessible_ids = family.transactions.joins(entry: :account).merge(Account.accessible_by(user)).select(:id)
      transfer = Transfer.where(inflow_transaction_id: accessible_ids, outflow_transaction_id: accessible_ids)
        .includes(outflow_transaction: :entry, inflow_transaction: :entry)
        .find_by(id: transfer_id)
      return nil unless transfer

      (transfer.outflow_transaction&.entry&.name || transfer.inflow_transaction&.entry&.name).presence
    end

    def lookup_statement_name(id)
      return nil unless user&.family && valid_uuid?(id) && AccountStatement.statement_manager?(user)

      statement = family.account_statements.find_by(id: id)
      statement.filename.presence if statement&.viewable_by?(user)
    end

    def lookup_pdf_import_name(id)
      return nil unless user&.family && valid_uuid?(id)

      pdf_import = family.imports.find_by(id: id, type: "PdfImport")
      pdf_import.pdf_filename.presence if pdf_import&.viewable_by?(user)
    end

    # To save tokens, we provide the AI metadata about the series and a flat
    # array of raw numeric values it can infer dates from. Currency is stated
    # once here instead of formatting every value; the system prompt's
    # formatting rules cover rendering. Values round to the currency's own
    # precision (BTC carries 8 decimals, OMR 3), never a flat 2.
    def to_ai_time_series(series)
      currency = series.values.first&.trend&.current&.currency
      precision = currency&.default_precision || 2

      {
        start_date: series.start_date,
        end_date: series.end_date,
        interval: series.interval,
        currency: currency&.iso_code,
        values: series.values.map { |v| v.trend.current.amount.round(precision).to_f }
      }.compact
    end
end

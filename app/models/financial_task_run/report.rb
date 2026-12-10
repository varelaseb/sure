# What Aside reports at a run's end (docs/specs/financial-tasks.spec.html#run-detail):
# a one-line summary; each step in order, each wait on the owner with how long
# it took, and each payment with its amount, payee, paying account and the
# owner's signed approval; what changed in the kind's script; a link to the
# task in Aside; and, for a stopped run, the step it stopped at and what Aside
# needs, or that Aside could not be reached.
#
# Stored as the run's `report` JSON. Reading through this keeps the keys in
# one place for the page and for whatever writes the report.
class FinancialTaskRun::Report
  KEYS = %w[summary steps script_change aside_url stopped_at need unreachable].freeze
  STEP_KINDS = %w[step wait payment].freeze

  Step = Data.define(:kind, :text, :minutes, :amount, :payee, :account, :approved_at, :decision) do
    def wait? = kind == "wait"
    def payment? = kind == "payment"
    def signed? = decision.present?
  end

  def initialize(attributes)
    @attributes = (attributes || {}).to_h.deep_stringify_keys.slice(*KEYS)
  end

  def summary = string("summary")
  def script_change = string("script_change")
  def stopped_at = string("stopped_at")
  def need = string("need")
  def unreachable? = @attributes["unreachable"] == true

  # Only an http(s) link renders, so a report cannot plant a javascript: URL.
  def aside_url
    url = string("aside_url")
    url if RecurringTransaction.valid_payment_url?(url)
  end

  def steps
    @steps ||= Array(@attributes["steps"]).filter_map { |step| build_step(step) }
  end

  # Whether there is more to open than the run's row already says.
  def details?
    steps.any? || script_change.present? || aside_url.present?
  end

  def to_h
    {
      "summary" => summary,
      "steps" => steps.map { |step| step_hash(step) },
      "script_change" => script_change,
      "aside_url" => aside_url,
      "stopped_at" => stopped_at,
      "need" => need,
      "unreachable" => (true if unreachable?)
    }.compact
  end

  private
    def string(key)
      @attributes[key].to_s.strip.presence
    end

    def build_step(step)
      step = step.to_h.stringify_keys
      kind = step["kind"].to_s
      return unless kind.in?(STEP_KINDS)

      Step.new(
        kind: kind,
        text: step["text"].to_s.strip.presence,
        minutes: (Integer(step["minutes"]) rescue nil),
        amount: payment_amount(step),
        payee: step["payee"].to_s.strip.presence,
        account: step["account"].to_s.strip.presence,
        approved_at: (Time.zone.parse(step["approved_at"].to_s) rescue nil),
        decision: step["decision"].to_s.strip.presence
      )
    end

    def payment_amount(step)
      return if step["amount"].blank? || step["currency"].blank?

      Money.new(BigDecimal(step["amount"].to_s), step["currency"])
    rescue ArgumentError
      nil
    end

    def step_hash(step)
      {
        "kind" => step.kind,
        "text" => step.text,
        "minutes" => step.minutes,
        "amount" => step.amount&.amount&.to_s("F"),
        "currency" => step.amount&.currency&.iso_code,
        "payee" => step.payee,
        "account" => step.account,
        "approved_at" => step.approved_at&.iso8601,
        "decision" => step.decision
      }.compact
    end
end

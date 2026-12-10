# frozen_string_literal: true

# Brings statements filed before the file-name and shared-card rules in line
# with them: a statement whose period came only from its file name gets the
# period the name gives on its account, and a statement on one currency's
# account of a card gets its missing part on the other side. Safe to run
# again; dry_run reports each change without making it.
#
#   AccountStatement::Correction.run                      # dry run, every family
#   AccountStatement::Correction.run(family.account_statements, dry_run: false)
class AccountStatement::Correction
  Change = Data.define(:statement_id, :filename, :kind, :from, :to)

  def self.run(statements = AccountStatement.all, dry_run: true)
    new(statements, dry_run:).run
  end

  def initialize(statements, dry_run:)
    @statements = statements
    @dry_run = dry_run
  end

  def run
    @statements.where(source_statement_id: nil).includes(:account, :currency_parts).find_each.flat_map do |statement|
      [ correct_period(statement), file_part(statement) ].compact
    end
  end

  private
    def correct_period(statement)
      sources = Array(statement.sanitized_parser_output.to_h["metadata_sources"])
      return unless sources.include?("filename") && (sources & %w[pdf_text csv_dates]).empty?

      period = statement.filename_period
      return if period.nil? || period == (statement.period_start_on..statement.period_end_on)

      change = Change.new(statement.id, statement.filename, :period, period_text(statement.period_start_on, statement.period_end_on), period_text(period.begin, period.end))
      apply_period(statement, period) unless @dry_run
      change
    end

    def apply_period(statement, period)
      month = AccountStatement::MetadataDetector.filename_period(statement.filename).month
      output = statement.sanitized_parser_output.to_h.merge("filename_month" => month&.strftime("%Y-%m")).compact
      AccountStatement.transaction do
        statement.update!(period_start_on: period.begin, period_end_on: period.end, sanitized_parser_output: output)
        statement.currency_parts.each { _1.update!(period_start_on: period.begin, period_end_on: period.end) }
      end
    end

    def file_part(statement)
      return if statement.currency_parts.any?

      sibling = statement.currency_sibling
      return if sibling.nil?

      change = Change.new(statement.id, statement.filename, :part, nil, "#{sibling.name} (#{sibling.currency})")
      statement.file_sibling_part unless @dry_run
      change
    end

    def period_text(first, last)
      "#{first&.iso8601}..#{last&.iso8601}"
    end
end

require "test_helper"

# A synthetic collection, as a person or an agent gathers it outside Sure,
# brought in through an import session: the collection file, then two monthly
# card extracts that overlap on one transaction (docs/specs/data-ingest.spec.html).
class ImportSession::CollectionTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  CHUNKS = %w[collection.ndjson card_2026_10.ndjson card_2026_11.ndjson].freeze
  # The invalid record references an account the first chunk sends.
  CHUNKS_WITH_INVALID_RECORD = %w[collection.ndjson invalid_record.ndjson card_2026_11.ndjson].freeze

  COLLECTED_ACCOUNTS = {
    "Maple Test Chequing" => [ "CAD", "4350.00" ],
    "Andes Test Ahorros" => [ "COP", "5200000.00" ],
    "Harbor Test Checking" => [ "USD", "2750.00" ],
    "Maple Test Visa" => [ "CAD", "640.00" ],
    "Harbor Test Car Loan" => [ "USD", "12000.00" ],
    "Test Revenue Agency Balance Owing" => [ "CAD", "1800.00" ],
    "Loan to Sam Example" => [ "USD", "1500.00" ]
  }.freeze
  NOTHING_IMPORTED = { "accounts" => 0, "entries" => 0, "recurring_transactions" => 0, "transfers" => 0 }.freeze

  setup do
    @family = families(:empty)
  end

  test "dry run counts each kind of record and imports none of them" do
    session = start_session(client_session_id: "collection-dry-run")

    result = session.preflight

    assert result.valid?, result.error_message
    # The card account each extract sends again, and the transaction both
    # extracts carry, count once.
    counts = result.stats[:entity_counts]
    assert_equal 7, counts[:accounts]
    assert_equal 11, counts[:valuations]
    assert_equal 4, counts[:balances]
    assert_equal 5, counts[:recurring_transactions]
    assert_equal 13, counts[:transactions]
    assert_equal 1, counts[:transfers]
    assert session.reload.pending?
    assert_equal NOTHING_IMPORTED, collected_record_counts
  end

  test "dry run names the invalid record and nothing is imported" do
    session = start_session(client_session_id: "collection-invalid", chunks: CHUNKS_WITH_INVALID_RECORD)

    result = session.preflight

    assert_not result.valid?
    assert_equal [ "Chunk 2: Line 1 Transaction is missing required field(s): amount." ], result.error_messages
    assert_equal NOTHING_IMPORTED, collected_record_counts
  end

  test "publishing a collection with an invalid record imports none of its chunks and names the record" do
    session = start_session(client_session_id: "collection-invalid", chunks: CHUNKS_WITH_INVALID_RECORD)
    dry_run_errors = session.preflight.errors.map(&:stringify_keys)

    session.publish

    assert session.reload.failed?
    assert_equal "preflight_failed", session.error_details["code"]
    assert_equal dry_run_errors, session.error_details["errors"]
    assert_includes session.error_details["message"], "Chunk 2: Line 1 Transaction is missing required field(s): amount."
    assert session.imports.all?(&:pending?)
    assert_equal NOTHING_IMPORTED, collected_record_counts
  end

  test "publish creates every collected account in its own currency with its collected balance" do
    session = publish_collection

    assert session.complete?, session.error_details.inspect
    assert_equal COLLECTED_ACCOUNTS.keys.sort, @family.accounts.pluck(:name).sort
    assert_collected_balances

    # The family sync the publish queued works balances out from the opening
    # anchors and the transactions, and lands on the same current balances.
    @family.accounts.each { |account| materialize_balances(account) }
    assert_collected_balances
  end

  test "publishing the same collection again under the same session id imports each transaction once" do
    first = publish_collection(client_session_id: "collection-2026-11")
    published_counts = collected_record_counts

    second = publish_collection(client_session_id: "collection-2026-11")

    assert_equal first, second
    assert second.complete?
    assert_equal published_counts, collected_record_counts
    external_ids = @family.entries.where(entryable_type: "Transaction").pluck(:external_id)
    assert_equal 13, external_ids.size
    assert_equal external_ids.uniq, external_ids
    card = @family.accounts.find_by!(name: "Maple Test Visa")
    assert_equal 1, card.entries.where(external_id: "Transaction:card-tx-3").count
    assert_equal 640, card.balance
  end

  test "reverting the import removes every collected account" do
    session = publish_collection

    session.imports.each(&:revert)

    assert_empty @family.accounts.where(name: COLLECTED_ACCOUNTS.keys)
    assert_equal 0, @family.entries.count
  end

  test "statement coverage shows the agreeing month covered and the other mismatched" do
    publish_collection
    chequing = @family.accounts.find_by!(name: "Maple Test Chequing")
    materialize_balances(chequing)

    october = upload_statement(chequing, "maple_chequing_2026_10.pdf")
    november = upload_statement(chequing, "maple_chequing_2026_11.pdf")
    assert_equal [ Date.new(2026, 10, 1), Date.new(2026, 10, 31), BigDecimal("2450"), BigDecimal("3150") ],
                 [ october.period_start_on, october.period_end_on, october.opening_balance, october.closing_balance ]
    assert_equal [ Date.new(2026, 11, 1), Date.new(2026, 11, 30), BigDecimal("3150"), BigDecimal("4530") ],
                 [ november.period_start_on, november.period_end_on, november.opening_balance, november.closing_balance ]

    coverage = AccountStatement::Coverage.new(chequing, start_month: Date.new(2026, 10, 1), end_month: Date.new(2026, 11, 1))
    statuses = coverage.months.to_h { |month| [ month.date, month.status ] }

    assert_equal({ Date.new(2026, 10, 1) => "covered", Date.new(2026, 11, 1) => "mismatched" }, statuses)
  end

  test "the CAD to COP pair shows as one transfer between those accounts" do
    publish_collection
    chequing = @family.accounts.find_by!(name: "Maple Test Chequing")
    ahorros = @family.accounts.find_by!(name: "Andes Test Ahorros")
    outflow = chequing.entries.find_by!(external_id: "Transaction:tx-cad-to-cop").entryable
    inflow = ahorros.entries.find_by!(external_id: "Transaction:tx-cop-from-cad").entryable

    transfer = outflow.transfer

    assert transfer.confirmed?
    assert_equal transfer, inflow.transfer
    assert_equal [ chequing, ahorros ], [ transfer.from_account, transfer.to_account ]
    assert_equal [ "funds_movement", "funds_movement" ], [ outflow.reload.kind, inflow.reload.kind ]
  end

  # data-ingest spec #ext-business, on the collection's plainly business line.
  test "AI categorization tags the collection's coworking charge Business" do
    publish_collection
    clear_enqueued_jobs
    office = @family.categories.create!(name: "Office")
    checking = @family.accounts.find_by!(name: "Harbor Test Checking")
    coworking = checking.entries.find_by!(external_id: "Transaction:tx-usd-2").entryable
    use_ai_routes
    requests = stub_ai(:categorize) do |request|
      ids = request.schema.dig(:properties, :categorizations, :items, :properties, :transaction_id, :enum)
      { categorizations: ids.map do |id|
        { transaction_id: id, category_name: office.name, confidence: 0.9, business: id == coworking.id, business_confidence: 0.9 }
      end }
    end

    @family.auto_categorize_transactions_later(@family.transactions)
    ActiveJob::Base.execute(enqueued_jobs.shift.stringify_keys) until enqueued_jobs.empty?

    assert requests.any? { _1.input.to_s.include?(%("account":"Harbor Test Checking")) }
    business = @family.tags.find_by!(name: "Business")
    assert_equal [ coworking ], business.transactions.to_a
  end

  private
    def read_chunk(name)
      file_fixture("data_ingest/#{name}").read
    end

    def start_session(client_session_id:, chunks: CHUNKS)
      session = ImportSession.create_or_find_for!(
        family: @family,
        import_type: "SureImport",
        client_session_id: client_session_id,
        expected_chunks: chunks.size
      )
      chunks.each.with_index(1) do |name, sequence|
        session.attach_chunk!(
          sequence: sequence,
          client_chunk_id: name,
          content: read_chunk(name),
          filename: name,
          content_type: "application/x-ndjson"
        )
      end
      session
    end

    def publish_collection(client_session_id: "collection-2026-11")
      session = start_session(client_session_id: client_session_id)
      session.publish
      session.reload
    end

    # What a manual account's sync does to its balances.
    def materialize_balances(account)
      Balance::Materializer.new(account, strategy: :forward).materialize_balances
    end

    def assert_collected_balances
      COLLECTED_ACCOUNTS.each do |name, (currency, balance)|
        account = @family.accounts.find_by!(name: name)
        assert_equal [ currency, BigDecimal(balance) ], [ account.currency, account.balance ], name
      end
    end

    def upload_statement(account, filename)
      AccountStatement.create_from_upload!(
        family: @family,
        account: account,
        file: Rack::Test::UploadedFile.new(file_fixture("data_ingest/#{filename}"), "application/pdf", true, original_filename: filename)
      )
    end

    def collected_record_counts
      {
        "accounts" => @family.accounts.count,
        "entries" => @family.entries.count,
        "recurring_transactions" => @family.recurring_transactions.count,
        "transfers" => Transfer.joins(inflow_transaction: { entry: :account }).where(accounts: { family_id: @family.id }).count
      }
    end
end

require "test_helper"
require "ostruct"

class Assistant::ChangeLogTest < ActiveSupport::TestCase
  include ProviderTestHelper

  FunctionRequest = Provider::LlmConcept::ChatFunctionRequest

  # Saves a tag's new name, then rolls it back, as a tool whose write fails does.
  class RolledBackRename < Assistant::Function
    def self.name = "rolled_back_rename"
    def self.description = "Renames a tag, then rolls it back"

    def call(params = {})
      Tag.transaction(requires_new: true) do
        family.tags.find(params["id"]).update!(name: "Never")
        raise ActiveRecord::Rollback
      end
      { success: false }
    end
  end

  setup do
    @user = users(:family_admin)
    @message = messages(:chat1_user)
    @loan = accounts(:loan)
  end

  test "a balance change logs one line naming the loan, its balance before and after, and the chat and message" do
    lines = logged_lines("update_account", { "account_id" => @loan.id, "balance" => 450000 })

    loan_lines = lines.select { |line| line["type"] == "Account" }
    assert_equal 1, loan_lines.size
    line = loan_lines.first
    assert_equal "Mortgage Loan", line["name"]
    assert_equal "updated", line["change"]
    assert_equal "update_account", line["tool"]
    assert_equal({ "before" => "500000.0", "after" => "450000.0" }, line["values"]["balance"])
    assert_equal [ @message.chat_id, @message.id ], [ line["chat_id"], line["message_id"] ]
    assert Time.iso8601(line["at"])
  end

  test "a read-only tool writes no line" do
    assert_empty logged_lines("get_accounts", {})
  end

  test "a read tool that fetches and stores an exchange rate writes no line" do
    ExchangeRate.delete_all
    ExchangeRatePair.delete_all
    provider = mock
    ExchangeRate.stubs(:provider).returns(provider)
    provider.expects(:fetch_exchange_rate)
            .returns(provider_success_response(OpenStruct.new(from: "KZT", to: "RUB", date: Date.current, rate: 0.16)))

    assert_difference [ "ExchangeRate.count", "ExchangeRatePair.count" ], 1 do
      assert_empty logged_lines("get_exchange_rate", { "from" => "KZT", "to" => "RUB" })
    end
  end

  test "a memory rewrite logs only that document, named as Memory" do
    @user.update!(preferences: @user.preferences.merge("dashboard_section_order" => %w[a b]))

    line = logged_lines("update_memory", { "document" => "strategy", "text" => "Pay the highest interest first." }).sole

    assert_equal [ "updated", "Memory", @user.id, "Strategy" ], line.values_at("change", "type", "id", "name")
    assert_equal({ "text" => { "before" => "", "after" => "Pay the highest interest first." } }, line["values"])
  end

  test "a created thing has no before" do
    line = logged_lines("create_tag", { "name" => "Vacation" }).sole

    assert_equal [ "created", "Tag", "Vacation" ], line.values_at("change", "type", "name")
    assert_equal({ "after" => "Vacation" }, line["values"]["name"])
  end

  test "a removed transaction is one line with no after" do
    transaction = transactions(:one)
    entry = transaction.entry

    line = logged_lines("delete_transaction", { "id" => transaction.id }).sole

    assert_equal [ "removed", "Entry", entry.id, entry.name ], line.values_at("change", "type", "id", "name")
    assert_equal({ "before" => entry.name }, line["values"]["name"])
  end

  test "a transaction's category and tag go on its entry's one line" do
    transaction = transactions(:one)
    category = categories(:income)

    # Its fixture tags are one and two: keeping one drops two.
    line = logged_lines("update_transaction", { "id" => transaction.id, "category_id" => category.id, "tag_ids" => [ tags(:one).id ] }).sole

    assert_equal [ "updated", "Entry", transaction.entry.id ], line.values_at("change", "type", "id")
    assert_equal({ "before" => categories(:food_and_drink).id, "after" => category.id }, line["values"]["transaction.category_id"])
    assert_equal({ "before" => tags(:two).id, "after" => nil }, line["values"]["tagging.tag_id"])
  end

  test "a change rolled back writes no line" do
    tag = tags(:one)

    assert_empty logged_lines("rolled_back_rename", { "id" => tag.id }, functions: [ RolledBackRename.new(@user) ])
    assert_not_equal "Never", tag.reload.name
  end

  test "a change outside a tool call writes no line" do
    log = capture_log { @loan.update!(name: "Not asked") }

    assert_not_includes log, Assistant::ChangeLog::LOG_TAG
  end

  private
    def logged_lines(tool, args, functions: Assistant.function_classes(@user).map { |fn| fn.new(@user) })
      caller = Assistant::FunctionToolCaller.new(functions)
      request = FunctionRequest.new(id: "call_1", call_id: "call_1", function_name: tool, function_args: args.to_json)

      log = capture_log { caller.fulfill_requests([ request ], message: @message) }
      log.lines.filter_map do |line|
        JSON.parse(line.split(Assistant::ChangeLog::LOG_TAG, 2).last) if line.include?(Assistant::ChangeLog::LOG_TAG)
      end
    end

    def capture_log
      io = StringIO.new
      original = Rails.logger
      Rails.logger = ActiveSupport::Logger.new(io)
      yield
      io.string
    ensure
      Rails.logger = original
    end
end

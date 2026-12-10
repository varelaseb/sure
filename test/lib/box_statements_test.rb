require "test_helper"
require "open3"

# Drives bin/box-statements with stubbed API answers (curl) and a stubbed herdr-say.
class BoxStatementsTest < ActiveSupport::TestCase
  SCRIPT = Rails.root.join("bin/box-statements").to_s

  BILL = { occurrence_id: "occ-1", bill: { id: "bill-1", name: "Bancolombia Visa" }, amount: "300.0", currency: "COP",
           due_on: "2026-12-07", kind: { id: "kind-1", name: "Pay Bancolombia card" }, run_started: false }.freeze

  ROW = { account: { id: "acc-1", name: "Savings", currency: "COP" }, month: "2026-11",
          period_start: "2026-11-01", period_end: "2026-11-30", ready_on: "2026-12-05" }.freeze

  setup do
    skip "jq is not installed" unless system("command -v jq >/dev/null")
    @dir = Dir.mktmpdir("box-statements")
    @state = File.join(@dir, "state")
    @stubs = File.join(@dir, "bin")
    FileUtils.mkdir_p([ @stubs, File.join(@dir, "octo") ])
    File.write(File.join(@dir, "octo/operator.toml"), %(pane = "w3:p2"\n))
    File.write(File.join(@dir, "key"), "read-key")
    stub "curl", <<~SH
      echo "$@" > "#{@dir}/curl-args"
      echo "$@" >> "#{@dir}/curl-urls"
      [ -f "#{@dir}/curl-fail" ] && exit 7
      out= url=
      while [ $# -gt 0 ]; do
        case $1 in
          -o) out=$2; shift ;;
          -H) case $2 in @*) cat "${2#@}" > "#{@dir}/curl-headers"; ls -l "${2#@}" > "#{@dir}/curl-headers-mode" ;; esac; shift ;;
          http*) url=$1 ;;
        esac
        shift
      done
      case $url in
        */financial_tasks/coming_due) cat "#{@dir}/bills" > "$out" ;;
        *) cat "#{@dir}/answer" > "$out" ;;
      esac
      printf '%s' "$(cat "#{@dir}/status" 2>/dev/null || echo 200)"
    SH
    stub "herdr-say", <<~SH
      printf '%s|%s\\n' "$1" "$2" >> "#{@dir}/said"
      exit "$(cat "#{@dir}/say-exit" 2>/dev/null || echo 0)"
    SH
    stub "octo-lite-state", %(echo "#{@dir}/octo"\n)
    answer ROW
    bills
  end

  teardown { FileUtils.remove_entry(@dir) if @dir }

  test "messages the operator on the day a statement becomes ready to upload" do
    check "2026-12-05"

    assert_equal [ "w3:p2|Sure: the November 2026 statement for Savings (COP) is ready to upload." ], said
    refute_includes said.join, "due"
    assert_includes File.read(File.join(@dir, "curl-urls")), "https://sure.50-116-46-9.sslip.io/api/v1/account_statements/to_upload"
  end

  test "names a quarter's statement by its first and last months" do
    answer ROW.merge(month: "2026-09", period_start: "2026-07-01", period_end: "2026-09-30", ready_on: "2026-10-05")

    check "2026-10-05"

    assert_equal [ "w3:p2|Sure: the July to September 2026 statement for Savings (COP) is ready to upload." ], said
    assert_equal "acc-1 2026-09 2026-10-05\n", File.read(File.join(@state, "statements-reminded"))
  end

  test "sends nothing the day after a reminder while the statement is still not in" do
    check "2026-12-05"
    check "2026-12-06"

    assert_equal 1, said.size
  end

  test "reminds again seven days after the last reminder, and weekly after that" do
    %w[2026-12-05 2026-12-11 2026-12-12 2026-12-18 2026-12-19].each { |day| check day }

    assert_equal 3, said.size
  end

  test "keeps no record of a statement gone from the list" do
    check "2026-12-05"
    answer
    check "2026-12-06"
    answer ROW
    check "2026-12-07"

    assert_equal 2, said.size
    assert_equal "acc-1 2026-11 2026-12-07\n", File.read(File.join(@state, "statements-reminded"))
  end

  test "a failed read sends nothing and is logged" do
    FileUtils.touch(File.join(@dir, "curl-fail"))

    _, status = check "2026-12-05"

    refute status.success?
    assert_empty said
    log = File.read(File.join(@state, "statements.log"))
    assert_includes log, "failed (curl exit 7)"
    refute_includes log, "read-key"
  end

  test "the key reaches curl in a header file only this user reads, never in its arguments" do
    check "2026-12-05"

    refute_includes File.read(File.join(@dir, "curl-args")), "read-key"
    assert_equal "X-Api-Key: read-key\n", File.read(File.join(@dir, "curl-headers"))
    assert_match(/\A-rw-------/, File.read(File.join(@dir, "curl-headers-mode")))
  end

  test "with no key file the operator is told once a day, and nothing is read" do
    File.delete(File.join(@dir, "key"))

    _, status = check "2026-12-05"
    check "2026-12-05"
    check "2026-12-06"

    refute status.success?
    refute File.exist?(File.join(@dir, "curl-args"))
    assert_equal 2, said.size
    assert_match %r{\Aw3:p2\|Sure daily check has no working API key: no readable key at .+, see docs/hosting/box-statements.md\z}, said.first
  end

  test "a key Sure refuses tells the operator once a day" do
    File.write(File.join(@dir, "status"), "401")

    _, status = check "2026-12-05"
    check "2026-12-05"

    refute status.success?
    assert_equal 1, said.size
    assert_includes said.first, "Sure refused the key at"
    assert_includes said.first, "(HTTP 401)"
  end

  test "a key that works again is alerted again the day it next fails" do
    File.write(File.join(@dir, "status"), "403")
    check "2026-12-05"
    File.write(File.join(@dir, "status"), "200")
    answer
    check "2026-12-05"
    File.write(File.join(@dir, "status"), "403")
    check "2026-12-05"

    assert_equal 2, said.size
  end

  test "an error answer other than a refused key is logged, and the operator is not told" do
    File.write(File.join(@dir, "status"), "500")

    _, status = check "2026-12-05"

    refute status.success?
    assert_empty said
    assert_includes File.read(File.join(@state, "statements.log")), "answered HTTP 500"
  end

  test "with no operator file the check logs it, sends nothing and leaves no temporary file" do
    File.delete(File.join(@dir, "octo/operator.toml"))

    out, status = check "2026-12-05"

    assert status.success?, out
    assert_empty said
    log = File.read(File.join(@state, "statements.log"))
    assert_includes log, "no operator pane in #{@dir}/octo/operator.toml"
    assert_includes log, "could not remind the operator of Savings (COP) 2026-11"
    assert_equal [ "bills-reminded", "statements-reminded", "statements.log" ], Dir.children(@state).sort
  end

  test "leaves no temporary file after a check" do
    check "2026-12-05"

    assert_equal [ "bills-reminded", "statements-reminded", "statements.log" ], Dir.children(@state).sort
  end

  test "exit 69 from herdr-say counts as sent and is not resent" do
    File.write(File.join(@dir, "say-exit"), "69")

    check "2026-12-05"
    check "2026-12-06"

    assert_equal 1, said.size
  end

  test "an undelivered reminder is sent three times, then tried again the next day" do
    File.write(File.join(@dir, "say-exit"), "1")
    check "2026-12-05"
    assert_equal 3, said.size

    File.write(File.join(@dir, "say-exit"), "0")
    check "2026-12-06"
    assert_equal 4, said.size
  end

  test "messages the operator once of a bill the day it comes within three days of its due date with no run started" do
    answer
    bills BILL.merge(due_on: "2026-12-08")

    check "2026-12-04"
    assert_empty said

    check "2026-12-05"
    check "2026-12-06"

    assert_equal [ "w3:p2|Sure: Bancolombia Visa, 300.0 COP, is due Tue 8 December with no task run started." ], said
    assert_includes File.read(File.join(@dir, "curl-urls")), "https://sure.50-116-46-9.sslip.io/api/v1/financial_tasks/coming_due"
  end

  test "sends nothing of a bill whose run was started" do
    answer
    bills BILL.merge(run_started: true)

    check "2026-12-05"

    assert_empty said
  end

  test "a bill first read past its due date is reminded once" do
    answer
    bills BILL.merge(due_on: "2026-12-01")

    check "2026-12-05"
    check "2026-12-06"

    assert_equal 1, said.size
  end

  test "keeps no record of a bill gone from the list" do
    answer
    bills BILL
    check "2026-12-05"
    bills
    check "2026-12-06"

    assert_equal "", File.read(File.join(@state, "bills-reminded"))
  end

  test "an undelivered bill reminder is tried again the next day" do
    answer
    bills BILL
    File.write(File.join(@dir, "say-exit"), "1")
    check "2026-12-05"
    File.write(File.join(@dir, "say-exit"), "0")
    check "2026-12-06"
    check "2026-12-07"

    assert_equal 4, said.size
    assert_includes said.last, "Bancolombia Visa"
  end

  test "a failed bills read still reminds of statements" do
    File.write(File.join(@dir, "bills"), "not json")

    _, status = check "2026-12-05"

    refute status.success?
    assert_equal 1, said.size
    assert_includes File.read(File.join(@state, "statements.log")), "bills: https://sure.50-116-46-9.sslip.io answered no bills list"
  end

  private
    def stub(name, body)
      path = File.join(@stubs, name)
      File.write(path, "#!/bin/sh\n#{body}")
      File.chmod(0o755, path)
    end

    def answer(*rows)
      File.write(File.join(@dir, "answer"), { data: rows }.to_json)
    end

    def bills(*rows)
      File.write(File.join(@dir, "bills"), { data: rows }.to_json)
    end

    def check(today)
      env = {
        "PATH" => "#{@stubs}:#{ENV.fetch("PATH")}",
        "SURE_DEPLOY_HOME" => @state,
        "SURE_STATEMENTS_KEY_FILE" => File.join(@dir, "key"),
        "SURE_STATEMENTS_TODAY" => today
      }
      Open3.capture2e(env, SCRIPT, "check")
    end

    def said
      path = File.join(@dir, "said")
      File.exist?(path) ? File.readlines(path, chomp: true) : []
    end
end

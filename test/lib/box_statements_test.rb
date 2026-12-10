require "test_helper"
require "open3"

# Drives bin/box-statements with a stubbed API answer (curl) and a stubbed herdr-say.
class BoxStatementsTest < ActiveSupport::TestCase
  SCRIPT = Rails.root.join("bin/box-statements").to_s

  ROW = { account: { id: "acc-1", name: "Savings", currency: "COP" }, month: "2026-11", ready_on: "2026-12-05" }.freeze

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
      [ -f "#{@dir}/curl-fail" ] && exit 22
      cat "#{@dir}/answer"
    SH
    stub "herdr-say", <<~SH
      printf '%s|%s\\n' "$1" "$2" >> "#{@dir}/said"
      exit "$(cat "#{@dir}/say-exit" 2>/dev/null || echo 0)"
    SH
    stub "octo-lite-state", %(echo "#{@dir}/octo"\n)
    answer ROW
  end

  teardown { FileUtils.remove_entry(@dir) if @dir }

  test "messages the operator on the day a statement becomes ready to upload" do
    check "2026-12-05"

    assert_equal [ "w3:p2|Sure: the November 2026 statement for Savings (COP) is ready to upload." ], said
    refute_includes said.join, "due"
    assert_includes File.read(File.join(@dir, "curl-args")), "https://sure.50-116-46-9.sslip.io/api/v1/account_statements/to_upload"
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
    assert_includes log, "failed (curl exit 22)"
    refute_includes log, "read-key"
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

  private
    def stub(name, body)
      path = File.join(@stubs, name)
      File.write(path, "#!/bin/sh\n#{body}")
      File.chmod(0o755, path)
    end

    def answer(*rows)
      File.write(File.join(@dir, "answer"), { data: rows }.to_json)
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

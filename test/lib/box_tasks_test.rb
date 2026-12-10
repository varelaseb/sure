require "test_helper"
require "open3"

# Drives bin/box-tasks with Sure's API (curl), the browser-job route to Aside and herdr-say stubbed.
class BoxTasksTest < ActiveSupport::TestCase
  SCRIPT = Rails.root.join("bin/box-tasks").to_s

  BILL_RUN = {
    id: "11111111-1111-4111-8111-111111111111", state: "with_aside",
    kind: { id: "kind-1", name: "Pay Bancolombia card" }, first_run: false, started_at: "2026-12-10T14:00:00Z",
    bill: { id: "bill-1", occurrence_id: "occ-1", payee: "Bancolombia Visa", amount: "300.0", currency: "COP",
            due_on: "2026-12-13", account: { id: "acc-1", name: "Ahorros" } },
    report: {}
  }.freeze
  KIND_RUN = {
    id: "22222222-2222-4222-8222-222222222222", state: "with_aside",
    kind: { id: "kind-2", name: "Fetch BMO statement" }, first_run: true, started_at: "2026-12-10T14:00:00Z",
    bill: nil, report: {}
  }.freeze

  setup do
    skip "jq is not installed" unless system("command -v jq >/dev/null")
    @dir = Dir.mktmpdir("box-tasks")
    @state = File.join(@dir, "state")
    @stubs = File.join(@dir, "bin")
    FileUtils.mkdir_p([ @stubs, File.join(@dir, "octo"), File.join(@dir, "jobs"), File.join(@dir, "reports") ])
    File.write(File.join(@dir, "octo/operator.toml"), %(pane = "w3:p2"\n))
    File.write(File.join(@dir, "key"), "write-key")
    stub "curl", <<~SH
      echo "$@" >> "#{@dir}/curl-args"
      method=GET out= url= body=
      while [ $# -gt 0 ]; do
        case $1 in
          -X) method=$2; shift ;;
          -o) out=$2; shift ;;
          --data-binary) body=${2#@}; shift ;;
          -H) case $2 in @*) cat "${2#@}" > "#{@dir}/curl-headers" ;; esac; shift ;;
          -w) shift ;;
          http*) url=$1 ;;
        esac
        shift
      done
      id=$(echo "$url" | sed -n 's|.*/runs/\\([^/]*\\)/.*|\\1|p')
      code=200
      case $method,$url in
        GET,*/runs/to_relay)
          code=$(cat "#{@dir}/list-status" 2>/dev/null || echo 200)
          cat "#{@dir}/runs" > "$out" ;;
        POST,*/take)
          echo "$id" >> "#{@dir}/taken"
          # A take whose answer is lost, landed in Sure or not: curl times out.
          if [ -f "#{@dir}/take-lost" ]; then
            [ ! -f "#{@dir}/take-landed" ] || echo 409 > "#{@dir}/take-status"
            rm "#{@dir}/take-lost"
            exit 28
          fi
          code=$(cat "#{@dir}/take-status" 2>/dev/null || echo 200)
          jq --arg id "$id" '{data: (.data[] | select(.id == $id))}' "#{@dir}/runs" > "$out" ;;
        POST,*/report)
          code=$(cat "#{@dir}/report-status" 2>/dev/null || echo 200)
          [ "$code" != 200 ] || cp "$body" "#{@dir}/reports/$id.json"
          echo '{}' > "$out" ;;
      esac
      printf '%s' "$code"
    SH
    stub "route", <<~SH
      echo "$@" > "#{@dir}/route-args"
      echo "$PPID" >> "#{@dir}/workers"
      job=$(cat)
      id=$(printf '%s\\n' "$job" | sed -n 's/.*, run \\([0-9a-f-]*\\),.*/\\1/p' | head -n 1)
      printf '%s\\n' "$job" > "#{@dir}/jobs/$id"
      while [ -f "#{@dir}/hold-$id" ]; do sleep 0.05; done
      cat "#{@dir}/answer-$id" 2>/dev/null || printf 'Paid it.\\n\\nDone\\n'
      exit "$(cat "#{@dir}/exit-$id" 2>/dev/null || echo 0)"
    SH
    stub "herdr-say", %(printf '%s|%s\\n' "$1" "$2" >> "#{@dir}/said"\n)
    stub "octo-lite-state", %(echo "#{@dir}/octo"\n)
    runs BILL_RUN
  end

  teardown do
    Dir.glob(File.join(@dir.to_s, "hold-*")).each { |hold| File.delete(hold) }
    # Each job's process writes into the folder until it ends.
    lines("workers").map(&:to_i).each { |pid| wait_until { !alive?(pid) } } if @dir
    FileUtils.remove_entry(@dir) if @dir
  end

  test "a run's job names the kind, the bill, its first run or not, and the approval it waits for" do
    _, status = relay
    assert status.success?

    job = wait_for("jobs/#{BILL_RUN[:id]}")
    assert_includes job, %(Sure financial task "Pay Bancolombia card", run #{BILL_RUN[:id]})
    assert_includes job, "pay Bancolombia Visa 300.0 COP, due 2026-12-13, from the account Ahorros"
    assert_includes job, %(its script is the Aside skill "Pay Bancolombia card" in the Finance project)
    assert_includes job, "wait for his approval of that one payment"
    assert_includes job, "decision you sign"
    assert_includes job, "never its value"
    assert_includes job, "stop and ask the owner on the Mac"
    assert_includes job, "```sure-report"
    assert_equal [ BILL_RUN[:id] ], lines("taken")
  end

  test "a kind's first run asks Aside to work it out with the owner and write its script" do
    runs KIND_RUN

    relay
    job = wait_for("jobs/#{KIND_RUN[:id]}")

    assert_includes job, "This run pays no bill Sure names"
    assert_includes job, %(First run: this task kind has never run, so it has no script.)
    assert_includes job, %(write its script as the Aside skill "Fetch BMO statement" in the Finance project)
  end

  test "Aside's report comes back to the run as done" do
    answer BILL_RUN, <<~TEXT, exit: 0
      Paid the card.

      ```sure-report
      {"summary": "Paid Bancolombia Visa 300 COP",
       "steps": [{"kind": "wait", "text": "Bank code", "minutes": 2},
                 {"kind": "payment", "text": "Paid", "amount": "300.0", "currency": "COP", "payee": "Bancolombia Visa",
                  "account": "Ahorros", "approved_at": "2026-12-10T14:05:00Z", "decision": "approved, signed"}],
       "script_change": "Added the new login page"}
      ```
      Done
    TEXT

    relay
    body = report_of(BILL_RUN)

    assert_equal "done", body["outcome"]
    assert_equal "Paid Bancolombia Visa 300 COP", body.dig("report", "summary")
    assert_equal "approved, signed", body.dig("report", "steps", 1, "decision")
    assert_equal "Added the new login page", body.dig("report", "script_change")
    wait_until { !File.exist?(File.join(@state, "task-runs", BILL_RUN[:id])) }
  end

  test "a stopped run names the step and what Aside needs, from its report or else its verdict" do
    answer BILL_RUN, <<~TEXT, exit: 1
      ```sure-report
      {"summary": "Stopped at sign-in", "stopped_at": "Sign in to Bancolombia"}
      ```
      Not done: the bank asks for a new device code
    TEXT

    relay
    body = report_of(BILL_RUN)

    assert_equal "stopped", body["outcome"]
    assert_equal "Sign in to Bancolombia", body.dig("report", "stopped_at")
    assert_equal "the bank asks for a new device code", body.dig("report", "need")
  end

  test "a job the route gave up on is written back unreachable" do
    answer BILL_RUN, "Aside could not be reached: its Mac stayed offline within the route's bound of 1s.\n", exit: 75

    relay
    body = report_of(BILL_RUN)

    assert_equal({ "outcome" => "unreachable" }, body)
  end

  test "a pass waits on no job, and each run's report comes back on its own" do
    runs BILL_RUN, KIND_RUN
    FileUtils.touch(File.join(@dir, "hold-#{BILL_RUN[:id]}"))

    _, status = relay

    assert status.success?
    assert_equal({ "outcome" => "done", "report" => { "summary" => "Aside reported the task done with no report" } }, report_of(KIND_RUN))
    refute File.exist?(File.join(@dir, "reports/#{BILL_RUN[:id]}.json"))

    runs
    relay
    refute File.exist?(File.join(@dir, "reports/#{BILL_RUN[:id]}.json")), "a job still with Aside is left to its own process"

    File.delete(File.join(@dir, "hold-#{BILL_RUN[:id]}"))
    assert_equal "done", report_of(BILL_RUN)["outcome"]
  end

  test "a run another pass already took gets no job" do
    File.write(File.join(@dir, "take-status"), "409")

    _, status = relay

    assert status.success?
    assert_equal [ BILL_RUN[:id] ], lines("taken")
    assert_empty Dir.children(File.join(@dir, "jobs"))
    assert_empty Dir.children(File.join(@state, "task-runs"))
  end

  test "a take that landed with its answer lost is written back stopped, so Do it comes back" do
    FileUtils.touch([ File.join(@dir, "take-lost"), File.join(@dir, "take-landed") ])

    _, status = relay

    refute status.success?
    assert File.directory?(File.join(@state, "task-runs", BILL_RUN[:id])), "the run stays for the next pass"

    runs # Sure lists a taken run no more.
    relay

    body = report_of(BILL_RUN)
    assert_equal "stopped", body["outcome"]
    assert_equal "Press Do it again", body.dig("report", "need")
    assert_empty Dir.children(File.join(@dir, "jobs"))
    assert_empty Dir.children(File.join(@state, "task-runs"))
    assert_equal 2, lines("taken").size
  end

  test "a take that never landed is taken again on the next pass and its job sent" do
    FileUtils.touch(File.join(@dir, "take-lost"))

    relay
    relay

    assert_includes wait_for("jobs/#{BILL_RUN[:id]}"), "run #{BILL_RUN[:id]}"
    assert_equal "done", report_of(BILL_RUN)["outcome"]
    assert_equal 2, lines("taken").size
  end

  test "a take retried after its run left Sure drops the run, never taking it again" do
    FileUtils.touch(File.join(@dir, "take-lost"))
    relay
    assert File.directory?(File.join(@state, "task-runs", BILL_RUN[:id])), "the run stays for the next pass"

    File.write(File.join(@dir, "take-status"), "404")
    runs # Sure lists a run it no longer has no more.
    _, status = relay
    assert status.success?
    relay

    assert_empty Dir.children(File.join(@state, "task-runs"))
    assert_empty Dir.children(File.join(@dir, "jobs"))
    assert_empty Dir.children(File.join(@dir, "reports"))
    assert_equal 2, lines("taken").size
    assert_includes log, "run #{BILL_RUN[:id]}: no longer in Sure"
  end

  test "a report Sure did not take is written back on the next pass" do
    File.write(File.join(@dir, "report-status"), "500")
    relay
    wait_until { log.include?("answered HTTP 500") }
    pid = File.read(File.join(@state, "task-runs", BILL_RUN[:id], "pid")).to_i
    wait_until { !alive?(pid) }

    File.delete(File.join(@dir, "report-status"))
    runs
    relay

    assert_equal "done", report_of(BILL_RUN)["outcome"]
    assert_equal 1, lines("taken").size
  end

  test "a taken run whose job's process is gone with no end is reported stopped" do
    runs
    dir = File.join(@state, "task-runs", BILL_RUN[:id])
    FileUtils.mkdir_p(dir)
    FileUtils.touch(File.join(dir, "taken"))
    File.write(File.join(dir, "pid"), dead_pid.to_s)

    relay

    body = report_of(BILL_RUN)
    assert_equal "stopped", body["outcome"]
    assert_equal "The box task relay lost this run before Aside reported", body.dig("report", "summary")
    refute File.exist?(dir)
  end

  test "the key reaches curl in a header file, never in its arguments" do
    relay
    report_of(BILL_RUN)

    refute_includes File.read(File.join(@dir, "curl-args")), "write-key"
    assert_equal "X-Api-Key: write-key\n", File.read(File.join(@dir, "curl-headers"))
  end

  test "with no key the operator is told once a day, and nothing is read" do
    File.delete(File.join(@dir, "key"))

    relay
    relay

    refute File.exist?(File.join(@dir, "curl-args"))
    assert_equal 1, said.size
    assert_match %r{\Aw3:p2\|Sure task relay has no working API key: no readable key at .+, see docs/hosting/box-tasks.md\z}, said.first
  end

  test "a key Sure refuses tells the operator" do
    File.write(File.join(@dir, "list-status"), "401")

    relay

    assert_equal 1, said.size
    assert_includes said.first, "Sure refused the key at"
    assert_empty Dir.children(File.join(@dir, "jobs"))
  end

  private
    def stub(name, body)
      path = File.join(@stubs, name)
      File.write(path, "#!/bin/sh\n#{body}")
      File.chmod(0o755, path)
    end

    def runs(*rows)
      File.write(File.join(@dir, "runs"), { data: rows }.to_json)
    end

    def answer(run, text, exit:)
      File.write(File.join(@dir, "answer-#{run[:id]}"), text)
      File.write(File.join(@dir, "exit-#{run[:id]}"), exit.to_s)
    end

    def relay
      env = {
        "PATH" => "#{@stubs}:#{ENV.fetch("PATH")}",
        "SURE_DEPLOY_HOME" => @state,
        "SURE_TASKS_KEY_FILE" => File.join(@dir, "key"),
        "SURE_TASKS_ROUTE" => File.join(@stubs, "route")
      }
      Open3.capture2e(env, SCRIPT, "relay")
    end

    def wait_until(seconds: 10)
      deadline = Time.now + seconds
      sleep 0.05 until yield || Time.now > deadline
      assert yield, "timed out waiting"
    end

    def wait_for(name)
      path = File.join(@dir, name)
      wait_until { File.exist?(path) && File.size?(path) }
      File.read(path)
    end

    def report_of(run)
      JSON.parse(wait_for("reports/#{run[:id]}.json"))
    end

    def dead_pid
      pid = Process.spawn("true")
      Process.wait(pid)
      pid
    end

    def alive?(pid)
      Process.kill(0, pid)
      true
    rescue Errno::ESRCH
      false
    end

    def lines(name)
      path = File.join(@dir, name)
      File.exist?(path) ? File.readlines(path, chomp: true) : []
    end

    def said = lines("said")
    def log = File.read(File.join(@state, "tasks.log"))
end

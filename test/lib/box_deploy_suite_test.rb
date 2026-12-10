require "test_helper"
require "open3"

# Drives bin/box-deploy suite on a commit whose bin/rails is a stub, with bundle, psql and dropdb
# stubbed, to see suite runs go on beside a release and each other, each on its own databases.
class BoxDeploySuiteTest < ActiveSupport::TestCase
  SCRIPT = Rails.root.join("bin/box-deploy").to_s

  setup do
    @dir = Dir.mktmpdir("box-deploy-suite")
    @state = File.join(@dir, "state")
    @stubs = File.join(@dir, "bin")
    @dbs = File.join(@dir, "dbs")
    @origin = File.join(@dir, "origin")
    FileUtils.mkdir_p([ @stubs, @dbs, File.join(@origin, "bin") ])

    # db:test:prepare makes the run's database, the tests its workers' two; a run waits at its tests
    # until the number of runs in "barrier" are there at once.
    rails = File.join(@origin, "bin/rails")
    File.write(rails, <<~SH)
      #!/bin/sh
      case "$1" in
        db:test:prepare) touch "#{@dbs}/$POSTGRES_DB" ;;
        test)
          touch "#{@dbs}/${POSTGRES_DB}_0" "#{@dbs}/${POSTGRES_DB}_1"
          echo "$POSTGRES_DB" >> "#{@dir}/running"
          want=$(cat "#{@dir}/barrier" 2>/dev/null || echo 1)
          i=0
          while [ "$(wc -l < "#{@dir}/running")" -lt "$want" ]; do
            i=$((i + 1)); [ $i -lt 300 ] || exit 3; sleep 0.1
          done
          echo "5 runs, 5 assertions, 0 failures, 0 errors, 0 skips"
          [ ! -f "#{@dir}/tests-fail" ] ;;
      esac
    SH
    File.chmod(0o755, rails)
    git = ->(*args) { system("git", "-C", @origin, *args, exception: true, out: File::NULL) }
    git.call("init", "--quiet", "--initial-branch=main")
    git.call("add", "-A")
    git.call("-c", "user.name=Test", "-c", "user.email=test@example.com", "commit", "--quiet", "-m", "Main")
    @sha = `git -C #{@origin} rev-parse HEAD`.strip

    stub "octo-lite-lock", 'exec "$@"'
    stub "bundle", "exit 0"
    stub "psql", "ls #{@dbs}"
    stub "dropdb", <<~SH
      for name; do :; done
      echo "$name" >> "#{@dir}/dropped"
      rm -f "#{@dbs}/$name"
    SH
  end

  teardown do
    @held&.close
    FileUtils.remove_entry(@dir) if @dir
  end

  test "a suite run goes on while a release holds the deploy lock" do
    FileUtils.mkdir_p(@state)
    @held = File.open(File.join(@state, "deploy.lock"), File::CREAT | File::WRONLY)
    @held.flock(File::LOCK_EX)

    output, status = suite

    assert status.success?, output
    assert_match(/#{@sha} suite passed/, log)
    assert File.exist?(File.join(@state, "pass-#{tree}"))
  end

  test "a suite run goes on while a deploy builds" do
    stub "docker", <<~SH
      case "$1" in
        build)
          cat > /dev/null
          touch "#{@dir}/building"
          i=0
          while [ ! -f "#{@dir}/build-go" ]; do i=$((i + 1)); [ $i -lt 300 ] || exit 3; sleep 0.1; done ;;
      esac
    SH
    stub "ssh", "exit 255"
    deploying = Thread.new { box_deploy("deploy", @sha, @origin) }
    wait_for(File.join(@dir, "building"))

    output, status = suite

    assert status.success?, output
    assert_not File.exist?(File.join(@dir, "build-go")), "the deploy's build ended first"
    FileUtils.touch(File.join(@dir, "build-go"))
    output, = deploying.value
    assert_match(/#{@sha} built on sure-dev/, log, output)
  end

  test "a run drops checkouts a dead run left, and keeps a live run's" do
    dead = File.join(@state, "suite.#{dead_pid}")
    live = File.join(@state, "suite.#{Process.pid}")
    FileUtils.mkdir_p([ dead, live ])

    output, status = suite

    assert status.success?, output
    assert_equal [ live ], Dir.glob(File.join(@state, "suite.*"))
  end

  test "suite runs go on at once, each on its own database, and drop them after" do
    File.write(File.join(@dir, "barrier"), "2")

    runs = 2.times.map { Thread.new { suite } }
    runs.each { |run| output, status = run.value; assert status.success?, output }

    used = File.readlines(File.join(@dir, "running"), chomp: true)
    assert_equal 2, used.uniq.size
    used.each { |db| assert_match(/\Asure_deploy_test_p\d+\z/, db) }
    assert_equal used.flat_map { |db| [ db, "#{db}_0", "#{db}_1" ] }.sort, dropped.sort
    assert_empty Dir.children(@dbs)
    assert_empty Dir.glob(File.join(@state, "suite.*"))
  end

  test "a failed suite drops its databases too" do
    FileUtils.touch(File.join(@dir, "tests-fail"))

    _, status = suite

    assert_not status.success?
    assert_match(/#{@sha} SUITE FAILED/, log)
    assert_empty Dir.children(@dbs)
  end

  test "a run drops databases a dead run left, and keeps a live run's and others" do
    dead = dead_pid
    left = [ "sure_deploy_test_p#{dead}", "sure_deploy_test_p#{dead}_0" ]
    kept = [ "sure_deploy_test_p#{Process.pid}", "sure_deploy_test_p#{Process.pid}_0", "sure_test", "sure_deploy_test" ]
    (left + kept).each { |db| FileUtils.touch(File.join(@dbs, db)) }

    output, status = suite

    assert status.success?, output
    assert_equal kept.sort, Dir.children(@dbs).sort
  end

  private
    def stub(name, body)
      path = File.join(@stubs, name)
      File.write(path, "#!/bin/sh\n#{body}")
      File.chmod(0o755, path)
    end

    def dead_pid
      pid = Process.spawn("true")
      Process.wait(pid)
      pid
    end

    # Bounded, so a run that waits on a lock fails rather than hangs.
    def suite = box_deploy("suite", @sha, @origin)

    def box_deploy(*args)
      env = { "PATH" => "#{@stubs}:#{ENV.fetch("PATH")}", "SURE_DEPLOY_HOME" => @state, "SURE_DEPLOY_ORIGIN" => @origin }
      Open3.capture2e(env, "timeout", "30", SCRIPT, *args)
    end

    def wait_for(path)
      300.times { return if File.exist?(path); sleep 0.1 }
      flunk "#{path} never appeared"
    end

    def tree = `git -C #{@origin} rev-parse #{@sha}^{tree}`.strip
    def dropped = File.exist?(File.join(@dir, "dropped")) ? File.readlines(File.join(@dir, "dropped"), chomp: true) : []
    def log = File.read(File.join(@state, "deploy.log"))
end

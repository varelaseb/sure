require "test_helper"
require "open3"

# Drives bin/box-deploy watch on a main whose newest commit is already deployed, with sudo and
# systemctl stubbed, to see it keep the box's units installed.
class BoxDeployUnitsTest < ActiveSupport::TestCase
  SCRIPT = Rails.root.join("bin/box-deploy").to_s
  UNITS = %w[
    sure-box-deploy.service sure-box-deploy.timer sure-box-statements.service sure-box-statements.timer
    sure-box-tasks.service sure-box-tasks.timer
  ].freeze

  setup do
    @dir = Dir.mktmpdir("box-deploy-units")
    @state = File.join(@dir, "state")
    @systemd = File.join(@dir, "systemd")
    @stubs = File.join(@dir, "bin")
    @origin = File.join(@dir, "origin")
    FileUtils.mkdir_p([ @stubs, @systemd, File.join(@origin, "config/box-deploy") ])
    UNITS.each { |unit| FileUtils.cp(Rails.root.join("config/box-deploy", unit), File.join(@origin, "config/box-deploy", unit)) }
    File.write(File.join(@origin, "compose.box.yml"), "services: {}\n")
    commit "Main"

    stub "sudo", <<~SH
      echo "$*" >> "#{@dir}/sudo"
      [ -f "#{@dir}/sudo-fail" ] && exit 1
      [ "$1" = -n ] && shift
      exec "$@"
    SH
    stub "systemctl", <<~SH
      echo "$*" >> "#{@dir}/systemctl"
      case "$1" in
        is-enabled) [ -f "#{@dir}/enabled-$3" ] ;;
        enable) shift 2; for unit; do touch "#{@dir}/enabled-$unit"; done ;;
      esac
    SH
  end

  teardown { FileUtils.remove_entry(@dir) if @dir }

  test "a watcher run installs the box's units and enables the statement and task timers" do
    watch

    UNITS.each { |unit| assert FileUtils.identical?(File.join(@origin, "config/box-deploy", unit), File.join(@systemd, unit)), unit }
    assert_includes systemctl, "daemon-reload"
    assert_includes systemctl, "enable --now sure-box-statements.timer sure-box-tasks.timer"
    assert_includes log, "box units installed from"
  end

  test "a run with the units current and the timer enabled changes nothing" do
    watch
    sudo_calls = sudo.size

    watch

    assert_equal sudo_calls, sudo.size
  end

  test "a task timer that is not enabled is enabled on the next run" do
    watch
    File.delete(File.join(@dir, "enabled-sure-box-tasks.timer"))

    watch

    assert File.exist?(File.join(@dir, "enabled-sure-box-tasks.timer"))
  end

  test "a merge that changes a unit installs it again on the next run" do
    watch
    File.write(File.join(@origin, "config/box-deploy/sure-box-statements.timer"), "[Timer]\nOnCalendar=*-*-* 15:00:00 UTC\n")
    commit "Move the check"

    watch

    assert_includes File.read(File.join(@systemd, "sure-box-statements.timer")), "15:00:00"
  end

  test "a merge that changes the watcher's own service installs it and reloads systemd, restarting nothing" do
    watch
    File.write(File.join(@origin, "config/box-deploy/sure-box-deploy.service"), "[Unit]\nAfter=docker.service\n")
    commit "Order the watcher after Docker"
    reloads = systemctl.count("daemon-reload")

    watch

    assert_includes File.read(File.join(@systemd, "sure-box-deploy.service")), "After=docker.service"
    assert_equal reloads + 1, systemctl.count("daemon-reload")
    assert_empty systemctl.grep(/restart|stop|start sure-box-deploy/)
  end

  test "a merge that changes the watcher's timer installs it and reloads systemd, restarting nothing" do
    watch
    File.write(File.join(@origin, "config/box-deploy/sure-box-deploy.timer"), "[Timer]\nOnUnitInactiveSec=2min\n")
    commit "Watch every two minutes"
    reloads = systemctl.count("daemon-reload")

    watch

    assert_includes File.read(File.join(@systemd, "sure-box-deploy.timer")), "OnUnitInactiveSec=2min"
    assert_equal reloads + 1, systemctl.count("daemon-reload")
    assert_empty systemctl.grep(/restart|stop|start sure-box-deploy/)
  end

  test "units that cannot be installed are logged once per tooling commit" do
    FileUtils.touch(File.join(@dir, "sudo-fail"))

    _, status = watch
    watch

    assert status.success?
    assert_equal 1, log.scan("BOX UNITS NOT INSTALLED").size
    assert_empty Dir.children(@systemd)
  end

  private
    def stub(name, body)
      path = File.join(@stubs, name)
      File.write(path, "#!/bin/sh\n#{body}")
      File.chmod(0o755, path)
    end

    # Each commit is marked deployed, so the watcher releases nothing.
    def commit(message)
      git = ->(*args) { system("git", "-C", @origin, *args, exception: true, out: File::NULL) }
      git.call("init", "--quiet", "--initial-branch=main") unless File.exist?(File.join(@origin, ".git"))
      git.call("add", "-A")
      git.call("-c", "user.name=Test", "-c", "user.email=test@example.com", "commit", "--quiet", "-m", message)
      sha = `git -C #{@origin} rev-parse HEAD`.strip
      FileUtils.mkdir_p(@state)
      File.write(File.join(@state, "outcome-#{sha}"), "deployed\n")
      checkout_tooling(sha)
    end

    # The tooling clone follows the deployed commit, as a watcher run that released it leaves it.
    def checkout_tooling(sha)
      repo = File.join(@state, "repo")
      return unless File.exist?(File.join(repo, ".git"))

      system("git", "-C", repo, "fetch", "--quiet", "origin", "main", exception: true)
      system("git", "-C", repo, "checkout", "--quiet", "--detach", sha, exception: true)
    end

    def watch
      env = {
        "PATH" => "#{@stubs}:#{ENV.fetch("PATH")}",
        "SURE_DEPLOY_HOME" => @state,
        "SURE_DEPLOY_ORIGIN" => @origin,
        "SURE_SYSTEMD_DIR" => @systemd
      }
      Open3.capture2e(env, SCRIPT, "watch")
    end

    def lines(name)
      path = File.join(@dir, name)
      File.exist?(path) ? File.readlines(path, chomp: true) : []
    end

    def sudo = lines("sudo")
    def systemctl = lines("systemctl")
    def log = File.read(File.join(@state, "deploy.log"))
end

require "test_helper"
require "open3"

# Drives bin/box-deploy watch on a main whose newest commit changes the deploy script, to see the
# rest of the run, the release included, come from the script that run checked out.
class BoxDeployWatchTest < ActiveSupport::TestCase
  SCRIPT = Rails.root.join("bin/box-deploy").to_s

  setup do
    @dir = Dir.mktmpdir("box-deploy-watch")
    @state = File.join(@dir, "state")
    @origin = File.join(@dir, "origin")
    @stubs = File.join(@dir, "bin")
    FileUtils.mkdir_p([ File.join(@origin, "bin"), @stubs ])
    # A release the old script would start stops at its suite, never reaching sure-app.
    File.write(File.join(@stubs, "bundle"), "#!/bin/sh\nexit 1\n")
    File.chmod(0o755, File.join(@stubs, "bundle"))

    File.write(File.join(@origin, "compose.box.yml"), "services: {}\n")
    File.write(File.join(@origin, "bin/box-deploy"), <<~SH)
      #!/bin/sh
      echo "$*" > "$SURE_DEPLOY_HOME/new-script"
      if flock -n "$SURE_DEPLOY_HOME/deploy.lock" true; then echo free; else echo held; fi > "$SURE_DEPLOY_HOME/lock"
      if flock -n "$SURE_DEPLOY_HOME/clone.lock" true; then echo free; else echo held; fi > "$SURE_DEPLOY_HOME/clone-lock"
    SH
    File.chmod(0o755, File.join(@origin, "bin/box-deploy"))
    git = ->(*args) { system("git", "-C", @origin, *args, exception: true, out: File::NULL) }
    git.call("init", "--quiet", "--initial-branch=main")
    git.call("add", "-A")
    git.call("-c", "user.name=Test", "-c", "user.email=test@example.com", "commit", "--quiet", "-m", "New tooling")
    @sha = `git -C #{@origin} rev-parse HEAD`.strip
  end

  teardown { FileUtils.remove_entry(@dir) if @dir }

  test "a run whose checkout changes the script releases with the checked-out script, still holding deploy.lock and freeing clone.lock" do
    output, status = Open3.capture2e(
      { "PATH" => "#{@stubs}:#{ENV.fetch("PATH")}", "SURE_DEPLOY_HOME" => @state, "SURE_DEPLOY_ORIGIN" => @origin },
      SCRIPT, "watch"
    )

    assert status.success?, output
    assert_equal "watched #{@sha}", read("new-script")
    assert_equal "held", read("lock")
    assert_equal "free", read("clone-lock")
    assert_not File.exist?(File.join(@state, "outcome-#{@sha}")), "the old script released the commit"
  end

  private
    def read(name)
      path = File.join(@state, name)
      File.exist?(path) ? File.read(path).strip : nil
    end
end

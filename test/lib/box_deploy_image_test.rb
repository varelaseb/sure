require "test_helper"
require "open3"

# Drives bin/box-deploy deploy with docker and ssh stubbed, to see the image built on sure-dev and
# streamed to sure-app, which builds nothing.
class BoxDeployImageTest < ActiveSupport::TestCase
  SCRIPT = Rails.root.join("bin/box-deploy").to_s

  setup do
    @dir = Dir.mktmpdir("box-deploy-image")
    @state = File.join(@dir, "state")
    @stubs = File.join(@dir, "bin")
    @origin = File.join(@dir, "origin")
    FileUtils.mkdir_p([ @stubs, File.join(@origin, "bin"), File.join(@origin, "config/box-deploy") ])
    %w[bin/box-deploy compose.example.yml compose.box.yml config/box-deploy/Caddyfile].each do |file|
      File.write(File.join(@origin, file), "#{file}\n")
    end
    git = ->(*args) { system("git", "-C", @origin, *args, exception: true, out: File::NULL) }
    git.call("init", "--quiet", "--initial-branch=main")
    git.call("add", "-A")
    git.call("-c", "user.name=Test", "-c", "user.email=test@example.com", "commit", "--quiet", "-m", "Main")
    @sha = `git -C #{@origin} rev-parse HEAD`.strip

    stub "octo-lite-lock", 'exec "$@"'
    stub "docker", <<~SH
      echo "$*" >> "#{@dir}/docker"
      case "$1 $2" in
        "build "*) cat > "#{@dir}/context.tar"; [ ! -f "#{@dir}/build-fail" ] ;;
        "image inspect") echo 350000000 ;;
        "save "*) if [ -f "#{@dir}/load-early" ]; then yes IMAGE; else echo IMAGE; fi ;;
      esac
    SH
    stub "ssh", <<~SH
      for cmd; do :; done
      echo "$cmd" >> "#{@dir}/ssh"
      case $cmd in
        *app-load*) [ -f "#{@dir}/load-early" ] && exit 1; cat >"#{@dir}/loaded"; [ -f "#{@dir}/load-exit" ] && exit "$(cat "#{@dir}/load-exit")" ;;
        *app-deploy*) echo "#{@sha} start: starting web-a from the image built on sure-dev"; echo "#{@sha} DEPLOYED in 5s" ;;
        *) cat > /dev/null ;;
      esac
      exit 0
    SH
  end

  teardown { FileUtils.remove_entry(@dir) if @dir }

  test "a deploy builds on sure-dev, copies the image to sure-app, and builds nothing there" do
    _, status = deploy

    assert status.success?
    assert_operator log.index("#{@sha} built on sure-dev"), :<, log.index("#{@sha} copied to sure-app")
    assert_operator log.index("#{@sha} copied to sure-app"), :<, log.index("#{@sha} DEPLOYED")
    assert_no_match(/building on sure-app/, log)
    assert_includes docker, "build --progress=plain -t sure-box:#{@sha} -"
    assert_includes `tar -tf #{File.join(@dir, "context.tar")}`, "compose.box.yml"
    assert_equal "IMAGE\n", File.read(File.join(@dir, "loaded"))
    assert_equal [ "ship", "app-init", "app-load #{@sha}", "app-deploy #{@sha}" ], ssh.map { |c| c[/app-\S+( \h+)?/] || "ship" }
    assert_equal "deployed", outcome
  end

  test "a build that fails on sure-dev is FAILED and leaves sure-app untouched" do
    FileUtils.touch(File.join(@dir, "build-fail"))

    _, status = deploy

    assert_not status.success?
    assert_match(/#{@sha} FAILED: image build on sure-dev failed/, log)
    assert_empty ssh
    assert_equal "failed", outcome
  end

  test "an ssh drop during the copy is tried again later, and the image stays" do
    File.write(File.join(@dir, "load-exit"), "255")

    deploy

    assert_match(/#{@sha} NOT DEPLOYED YET: copy to sure-app/, log)
    assert_equal "unreached", outcome
    assert_not ssh.any? { |c| c.include?("app-deploy") }
    assert_not docker.any? { |c| c.start_with?("image rm") }
  end

  test "a load that fails on sure-app is FAILED and the image goes from sure-dev" do
    File.write(File.join(@dir, "load-exit"), "1")

    deploy

    assert_match(/#{@sha} FAILED: app-load exited 1 on sure-app/, log)
    assert_equal "failed", outcome
    assert_includes docker, "image rm sure-box:#{@sha}"
  end

  test "a load that fails on sure-app before reading the image blames sure-app, not docker save" do
    FileUtils.touch(File.join(@dir, "load-early"))

    deploy

    assert_match(/#{@sha} FAILED: app-load exited 1 on sure-app \(docker save exited 141\)/, log)
    assert_no_match(/FAILED: docker save on sure-dev/, log)
    assert_equal "failed", outcome
  end

  test "a build caps sure-dev's build cache, keeping the warm layers" do
    deploy

    assert_operator docker.index("builder prune -f --max-used-space 8GB"), :>, docker.index { |c| c.start_with?("build ") }
  end

  private
    def stub(name, body)
      path = File.join(@stubs, name)
      File.write(path, "#!/bin/sh\n#{body}")
      File.chmod(0o755, path)
    end

    def deploy
      env = { "PATH" => "#{@stubs}:#{ENV.fetch("PATH")}", "SURE_DEPLOY_HOME" => @state, "SURE_DEPLOY_ORIGIN" => @origin }
      Open3.capture2e(env, SCRIPT, "deploy", "main", @origin)
    end

    def lines(name)
      path = File.join(@dir, name)
      File.exist?(path) ? File.readlines(path, chomp: true) : []
    end

    def docker = lines("docker")
    def ssh = lines("ssh")
    def log = File.read(File.join(@state, "deploy.log"))
    def outcome = File.read(File.join(@state, "outcome-#{@sha}")).strip
end

require "test_helper"
require "open3"

class BoxDeployTest < ActiveSupport::TestCase
  SCRIPT = Rails.root.join("bin/box-deploy").to_s
  KEY_LINE = /^WEB_PUSH_VAPID_(PUBLIC|PRIVATE)_KEY=/

  setup do
    @home = Dir.mktmpdir
    FileUtils.mkdir_p(File.join(@home, "sure/tooling/config/box-deploy"))
    FileUtils.cp(Rails.root.join("config/box-deploy/Caddyfile"), File.join(@home, "sure/tooling/config/box-deploy/"))
  end

  teardown { FileUtils.rm_rf(@home) }

  test "app-init makes a working push key pair once, beside the other secrets" do
    output = app_init
    env = read_env

    assert env["SECRET_KEY_BASE"].present?
    public_key, private_key = env.values_at("WEB_PUSH_VAPID_PUBLIC_KEY", "WEB_PUSH_VAPID_PRIVATE_KEY")
    assert WebPush::VapidKey.from_keys(public_key, private_key).curve.check_key
    assert_equal 65, Base64.urlsafe_decode64(public_key).bytesize
    assert_equal 0o600, File.stat(env_path).mode & 0o777
    refute_includes output, private_key

    before = File.read(env_path)
    app_init
    assert_equal before, File.read(env_path)
  end

  test "app-init adds push keys to an existing .env and leaves its secrets as they were" do
    existing = "SECRET_KEY_BASE=kept\nPOSTGRES_PASSWORD=kept-too\nAPP_DOMAIN=sure.example.com\n"
    write_env(existing)

    app_init
    contents = File.read(env_path)

    assert contents.start_with?(existing)
    assert_equal 2, contents.lines.grep(KEY_LINE).size
    env = read_env
    assert WebPush::VapidKey.from_keys(env["WEB_PUSH_VAPID_PUBLIC_KEY"], env["WEB_PUSH_VAPID_PRIVATE_KEY"]).curve.check_key
  end

  test "app-init never replaces a half-present pair, and fails naming it" do
    write_env("SECRET_KEY_BASE=kept\nWEB_PUSH_VAPID_PUBLIC_KEY=kept\n")
    before = File.read(env_path)

    output, status = run_app_init

    refute status.success?
    assert_match "holds one of WEB_PUSH_VAPID_PUBLIC_KEY and WEB_PUSH_VAPID_PRIVATE_KEY", output
    assert_equal before, File.read(env_path)
  end

  private
    def env_path = File.join(@home, "sure/.env")

    def write_env(contents)
      FileUtils.mkdir_p(File.dirname(env_path))
      File.write(env_path, contents)
      File.chmod(0o600, env_path)
    end

    def read_env
      File.readlines(env_path, chomp: true).to_h { |line| line.split("=", 2) }
    end

    def run_app_init
      Open3.capture2e({ "HOME" => @home, "SURE_APP_DOMAIN" => "sure.example.com" }, SCRIPT, "app-init")
    end

    def app_init
      output, status = run_app_init
      assert status.success?, output
      output
    end
end

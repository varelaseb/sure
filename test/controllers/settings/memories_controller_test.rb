require "test_helper"

class Settings::MemoriesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:family_admin)
    @member = users(:family_member)
    sign_in @admin
  end

  test "shows both documents as saved" do
    Assistant::Memory.new(@admin).update(strategy: "Pay the highest interest first.", other: "File taxes by April.")

    get settings_memory_url

    assert_response :success
    assert_select "textarea[name='memory[strategy]']", text: "Pay the highest interest first."
    assert_select "textarea[name='memory[other]']", text: "File taxes by April."
    assert_select "a[href='#{settings_memory_path}']"
  end

  test "saving writes what every later chat reads" do
    patch settings_memory_url, params: { memory: { strategy: "Smallest balance first.", other: "" } }

    assert_redirected_to settings_memory_url
    memory = Assistant::Memory.new(@admin.reload)
    assert_equal "Smallest balance first.", memory.strategy
    assert_includes Assistant.config_for(chats(:one))[:instructions], "Smallest balance first."
  end

  test "a document over the limit is not saved and the page says why" do
    patch settings_memory_url, params: { memory: { strategy: "x" * (Assistant::Memory::MAX_LENGTH + 1) } }

    assert_response :unprocessable_entity
    assert_equal "", Assistant::Memory.new(@admin.reload).strategy
  end

  test "an admin sees only their own memory, never a member's" do
    Assistant::Memory.new(@member).update(strategy: "Pay order: family loan first.")

    get settings_memory_url

    assert_response :success
    assert_select "textarea", text: /family loan/, count: 0
  end

  test "a member reaches their own memory, not the admin's" do
    Assistant::Memory.new(@admin).update(strategy: "Pay order: family loan first.")
    sign_in @member

    get settings_memory_url

    assert_response :success
    assert_select "textarea", text: /family loan/, count: 0
    assert_select "a[href='#{settings_memory_path}']"
  end
end

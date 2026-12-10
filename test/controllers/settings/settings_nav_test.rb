require "test_helper"

class Settings::SettingsNavTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
  end

  test "the list shows General and Transactions and a closed Advanced group" do
    Family.any_instance.stubs(:available_merchants_for).returns(Merchant.none)

    get accounts_path

    assert_response :success
    within_desktop_nav do
      assert_select "h3", text: I18n.t("settings.settings_nav.general_section_title")
      assert_select "h3", text: I18n.t("settings.settings_nav.transactions_section_title")
      assert_select "details:not([open]) summary", text: /#{I18n.t("settings.settings_nav.advanced_section_title")}/
      assert_select "details a[href='#{settings_api_keys_path}']"
      assert_select "details a[href='#{imports_path}']"
      assert_select "a[href='#{family_merchants_path}']", count: 0
    end
    assert_select "#mobile-settings-nav details:not([open]) a[href='#{settings_api_keys_path}']"
    assert_off_list recurring_transactions_path, family_merchants_path, settings_guides_path, changelog_path, feedback_path
  end

  test "Advanced shows open with its page marked when that page is showing" do
    get settings_api_keys_path

    assert_response :success
    within_desktop_nav do
      assert_select "details[open] a[href='#{settings_api_keys_path}'][aria-current=page]"
    end
    assert_select "#mobile-settings-nav details[open] a[href='#{settings_api_keys_path}'][aria-current=page]"
  end

  test "Merchants is listed under Transactions once the family has a merchant" do
    get accounts_path

    within_desktop_nav do
      assert_select "section:not(:has(details)) a[href='#{family_merchants_path}']"
    end
    assert_select "#mobile-settings-nav a[href='#{family_merchants_path}']"
  end

  test "Merchants is listed when its page lists only a recently unlinked merchant" do
    family = @user.family
    Transaction.joins(:entry).where(entries: { account_id: family.accounts.select(:id) }).update_all(merchant_id: nil)
    RecurringTransaction.where(merchant_id: family.merchants.select(:id)).update_all(merchant_id: nil)
    FamilyMerchantAssociation.where(merchant_id: family.merchants.select(:id)).delete_all
    family.merchants.delete_all
    assert_not family.available_merchants_for(@user).exists?, "precondition"
    unlinked = ProviderMerchant.create!(name: "Unlinked provider merchant", source: "plaid")
    FamilyMerchantAssociation.create!(family: family, merchant: unlinked, unlinked_at: 1.day.ago)

    get accounts_path

    within_desktop_nav do
      assert_select "a[href='#{family_merchants_path}']"
    end
  end

  test "members see no Advanced group" do
    sign_in users(:family_member)

    get settings_profile_path

    assert_response :success
    assert_select "nav details", count: 0
  end

  test "settings search still finds the pages left off the list" do
    Family.any_instance.stubs(:available_merchants_for).returns(Merchant.none)

    get accounts_path

    labels = css_select("[data-settings-search-target=item]").map { |item| item["data-search-label"] }
    %w[recurring_transactions_label merchants_label guides_label whats_new_label feedback_label api_keys_label imports_label].each do |key|
      assert_includes labels, I18n.t("settings.settings_nav.#{key}")
    end
  end

  test "next and previous links skip pages left off the list" do
    Family.any_instance.stubs(:available_merchants_for).returns(Merchant.none)

    get rules_path

    assert_select "a.md\\:flex", text: /#{I18n.t("settings.settings_nav_link_large.next")}/ do
      assert_select "[href='#{account_statements_path}']"
    end
  end

  test "next from Rules is Merchants once it is listed" do
    get rules_path

    assert_select "a.md\\:flex[href='#{family_merchants_path}']", text: /#{I18n.t("settings.settings_nav_link_large.next")}/
  end

  private
    def within_desktop_nav(&block)
      assert_select "nav.md\\:block", &block
    end

    def assert_off_list(*paths)
      paths.each do |path|
        assert_select "nav a[href='#{path}']", count: 0
      end
    end
end

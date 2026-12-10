# Builds a COP family whose one Bancolombia card has a COP side and a USD side,
# inside the test that asks for it, so no other test meets its USD account.
module CardFamily
  Built = Struct.new(:family, :user, :cop, :usd, keyword_init: true)

  def card_family
    @card_family ||= build_card_family
  end

  private
    def build_card_family
      family = Family.create!(name: "The Ospina Family", currency: "COP", country: "CO")
      family.create_subscription!(status: "active", stripe_id: "test_card_family")
      user = family.users.create!(
        email: "mateo@example.com", first_name: "Mateo", last_name: "Ospina",
        password: user_password_test, role: "admin", onboarded_at: 3.days.ago,
        show_sidebar: true, show_ai_sidebar: true, ui_layout: "dashboard"
      )
      side = ->(currency, balance, available_credit) do
        family.accounts.create!(name: "Bancolombia Mastercard Black 1179 (#{currency})", balance:, currency:,
                                owner: user, accountable: CreditCard.new(available_credit:))
      end

      Built.new(family:, user:, cop: side.("COP", 1_250_000, 5_000_000), usd: side.("USD", 320, 1500))
    end
end

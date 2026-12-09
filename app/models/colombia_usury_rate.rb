# Colombia's tasa de usura for a month: the effective yearly rate the
# Superintendencia Financiera certifies, kept by month in
# Setting.colombia_usury_rates ("2026-12" => "29.27"). Until a month's rate is
# published the latest earlier month's rate stands, and `month` says which one.
class ColombiaUsuryRate
  attr_reader :month, :effective_yearly_rate

  def self.for(date)
    rates = Setting.colombia_usury_rates.presence || {}
    key = rates.keys.select { |month| month <= date.strftime("%Y-%m") }.max
    key && new(month: Date.strptime(key, "%Y-%m"), effective_yearly_rate: BigDecimal(rates[key].to_s))
  end

  def self.store(month, effective_yearly_rate)
    Setting.colombia_usury_rates = (Setting.colombia_usury_rates.presence || {}).merge(month.strftime("%Y-%m") => effective_yearly_rate.to_s)
  end

  def initialize(month:, effective_yearly_rate:)
    @month = month
    @effective_yearly_rate = effective_yearly_rate
  end

  # (1 + EA)^(1/12) - 1, as a fraction.
  def monthly_rate
    BigDecimal(((1 + effective_yearly_rate.to_f / 100)**(1.0 / 12) - 1).to_s)
  end
end

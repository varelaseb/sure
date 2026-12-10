# frozen_string_literal: true

# Whether an account is on the family's monthly statements
# (AccountStatement::ToUpload). Prototype storage: a key in locked_attributes.
module Account::MonthlyStatement
  KEY = "monthly_statement"

  def monthly_statement?
    locked_attributes.to_h[KEY].present?
  end
  alias_method :monthly_statement, :monthly_statement?

  def monthly_statement=(value)
    attrs = locked_attributes.to_h
    self.locked_attributes = ActiveModel::Type::Boolean.new.cast(value) ? attrs.merge(KEY => Time.current) : attrs.except(KEY)
  end
end

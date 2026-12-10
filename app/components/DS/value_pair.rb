# The one part that draws a converted figure's two values
# (docs/specs/currency-conversion.spec.html#primary-look): the primary
# value, then the other, smaller and duller, beside it with the word naming
# it, market or conservative. On a narrow row the other wraps under the
# primary. A figure whose two values agree holds no converted amount and
# shows one value (#primary-shows-plain).
#
# `values` is the figure at each value, `{ conservative: Money, market: Money }`
# (ExchangeRate.at_each_value). `primary` is which one leads, the signed-in
# user's unless given. `size: :sm` sets the other value in text-xs beside a
# text-sm figure, `:md` in text-sm beside a larger one. `primary_class`
# and `primary_data` style and mark the primary figure, as a script that
# reads it alone needs; `format` passes to Money#format for both.
class DS::ValuePair < DesignSystemComponent
  OTHER_SIZES = { sm: "text-xs", md: "text-sm" }.freeze

  attr_reader :size, :primary_class, :primary_data, :format, :tag_name, :options

  def initialize(values:, primary: Current.primary_value, size: :md, primary_class: nil, primary_data: nil, format: {}, tag: :span, **options)
    @values = values.to_h.symbolize_keys
    @primary = primary.to_sym
    @size = OTHER_SIZES.key?(size) ? size : :md
    @primary_class = primary_class
    @primary_data = primary_data
    @format = format
    @tag_name = tag
    @options = options
  end

  def call
    content_tag(tag_name, **options.except(:class), class: class_names("inline-flex flex-wrap items-baseline gap-x-2 min-w-0", options[:class])) do
      safe_join([
        tag.span(primary_money.format(format), class: primary_class, data: primary_data),
        (tag.span(other_label, class: class_names(OTHER_SIZES.fetch(size), "font-normal text-secondary whitespace-nowrap")) if other?)
      ].compact, " ")
    end
  end

  def primary_money
    @values.fetch(@primary)
  end

  def other
    (@values.keys - [ @primary ]).first
  end

  def other?
    other_money = @values[other]
    other_money.present? && other_money.format(format) != primary_money.format(format)
  end

  private
    def other_label
      t("ds.value_pair.other.#{other}", amount: @values.fetch(other).format(format))
    end
end

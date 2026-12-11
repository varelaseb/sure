# frozen_string_literal: true

# The one part that draws loading skeleton placeholders across Sure
# (docs/specs/navigation.spec.html#loading-skeleton-rule). Built on the design
# system's `bg-loader` token with `motion-reduce:animate-none` so reduced-motion
# preferences disable pulsing everywhere at once. Decorative (`aria-hidden="true"`)
# by default.
#
# Variants:
# - `:line` (default) - text line bar (`h-4 w-full rounded-md`)
# - `:pill` - rounded-full badge or value bar (`h-6 w-16 rounded-full`)
# - `:circle` - circular avatar or icon placeholder (`size-10 rounded-full shrink-0`)
# - `:ring` - hollow circular ring (`size-44 rounded-full`, inner cutout in `bg-container`)
# - `:block` - rectangular surface block (`h-24 w-full rounded-xl`)
# - `:card` - `DS::Card` surface holding skeleton lines or caller block
# - `:row` - list row holding leading lines and a trailing figure, or caller block
class DS::Skeleton < DesignSystemComponent
  VARIANTS = %i[line pill circle ring block card row].freeze
  BASE_CLASSES = "bg-loader motion-reduce:animate-none"

  attr_reader :variant, :tag_name, :flush, :options

  def initialize(variant: :line, tag: :div, flush: false, **options)
    @variant = variant.to_sym
    @tag_name = tag
    @flush = flush
    @options = options

    raise ArgumentError, "Invalid variant: #{@variant}" unless VARIANTS.include?(@variant)
  end

  def call
    case variant
    when :card
      render_card
    when :row
      render_row
    when :ring
      render_ring
    else
      content_tag(tag_name, nil, **merged_options, class: shape_classes)
    end
  end

  private
    def merged_options
      opts = options.except(:class)
      opts[:aria] = { hidden: true }.merge(opts[:aria] || {}) unless opts.key?(:"aria-hidden")
      opts
    end

    def render_card
      render DS::Card.new(flush: flush, **merged_options, class: class_names({ "space-y-3" => !content? }, options[:class])) do
        if content?
          content
        else
          safe_join([
            bar("h-3 w-24"),
            bar("h-6 w-40"),
            bar("h-4 w-2/3")
          ])
        end
      end
    end

    def render_row
      content_tag(tag_name, **merged_options, class: class_names("flex items-center justify-between gap-3 py-3", options[:class])) do
        if content?
          content
        else
          safe_join([
            tag.div(class: "space-y-2 min-w-0 flex-1") { safe_join([ bar("h-4 w-36"), bar("h-3 w-24") ]) },
            bar("h-4 w-16 shrink-0")
          ])
        end
      end
    end

    def render_ring
      custom = options[:class]
      tokens = custom.to_s.split
      ring_classes = class_names(
        BASE_CLASSES,
        "shrink-0 rounded-full",
        ("size-44" unless dimension_specified?(tokens, :width) || dimension_specified?(tokens, :height)),
        ("p-5" unless padding_specified?(tokens)),
        custom
      )
      content_tag(tag_name, **merged_options, class: ring_classes) do
        tag.div(class: "size-full rounded-full bg-container")
      end
    end

    def shape_classes
      custom = options[:class]
      tokens = custom.to_s.split
      has_w = dimension_specified?(tokens, :width)
      has_h = dimension_specified?(tokens, :height)
      has_r = rounded_specified?(tokens)

      defaults = case variant
      when :line
        [ ("rounded-md" unless has_r), ("h-4" unless has_h), ("w-full" unless has_w) ]
      when :pill
        [ ("rounded-full" unless has_r), ("h-6" unless has_h), ("w-16" unless has_w) ]
      when :circle
        [ "shrink-0", ("rounded-full" unless has_r), ("size-10" unless has_w || has_h) ]
      when :block
        [ ("rounded-xl" unless has_r), ("h-24" unless has_h), ("w-full" unless has_w) ]
      end

      class_names(BASE_CLASSES, *defaults, custom)
    end

    def bar(classes)
      tag.div(class: class_names(BASE_CLASSES, "rounded-md", classes))
    end

    def dimension_specified?(tokens, axis)
      prefix = axis == :width ? "(?:w-|size-)" : "(?:h-|size-)"
      tokens.any? { |token| token.match?(/\A(?:[a-z0-9-]+:)*#{prefix}/) }
    end

    def rounded_specified?(tokens)
      tokens.any? { |token| token.match?(/\A(?:[a-z0-9-]+:)*rounded(?:\z|-)/) }
    end

    def padding_specified?(tokens)
      tokens.any? { |token| token.match?(/\A(?:[a-z0-9-]+:)*p(?:x|y|t|b|l|r)?-/) }
    end
end

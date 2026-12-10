# A linear progress bar: a rounded track filled to a percent, with accessible
# progressbar markup. The straight counterpart of DS::ProgressRing, sharing its
# track color. Marks or labels around the bar stay with the caller.
class DS::ProgressBar < DesignSystemComponent
  TONES = {
    success: "bg-success",
    warning: "bg-warning",
    destructive: "bg-destructive"
  }.freeze

  HEIGHTS = { md: "h-2", lg: "h-2.5" }.freeze

  attr_reader :label

  def initialize(percent:, label:, tone: :success, size: :md, **opts)
    @percent = percent
    @label = label
    @tone = tone.to_sym
    @size = size.to_sym
    @opts = opts
  end

  def clamped_percent
    @percent.to_i.clamp(0, 100)
  end

  def fill_classes
    class_names("block h-full rounded-full motion-safe:transition-[width] motion-safe:duration-1000 ease-out",
                TONES.fetch(@tone, TONES[:success]))
  end

  def track_classes
    class_names("relative rounded-full bg-(--budget-unused-fill) overflow-hidden",
                HEIGHTS.fetch(@size, HEIGHTS[:md]), @opts[:class])
  end

  def track_opts
    @opts.except(:class)
  end
end

# One of Home's cards below the pace card (docs/specs/home.spec.html#cards):
# its label, what it answers, and a quieter line, the whole card opening the
# page behind it. `post: true` makes the card a button that starts
# something, such as a new chat, with `params`. `link_data` goes on the
# link or button, such as the frame it opens in. A card with an `action`,
# such as a button that sets up what is missing, takes no `href`: the action
# is what it opens, under its label and title.
class UI::HomeCard < ApplicationComponent
  renders_one :leading
  renders_one :meta
  renders_one :trailing
  renders_one :action

  attr_reader :label, :title, :href, :params, :link_data, :opts

  def initialize(label:, title:, href: nil, post: false, params: {}, link_data: {}, **opts)
    @label = label
    @title = title
    @href = href
    @post = post
    @params = params
    @link_data = link_data
    @opts = opts
  end

  def link_classes
    "flex w-full items-center gap-3 p-4 lg:px-5 min-h-16 lg:min-h-0 text-left rounded-xl hover:bg-container-inset active:bg-container-inset-hover transition-colors focus-ring"
  end

  def post?
    @post
  end
end

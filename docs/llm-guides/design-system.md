# Design system

Consult [`app/assets/tailwind/sure-design-system.css`](../../app/assets/tailwind/sure-design-system.css)
and existing [`DS::*` components](../../app/components/DS/) before building UI.

- Use functional tokens: `text-primary`, `bg-container`, `border-primary`,
  `bg-warning/10`, `text-destructive`. Do not use raw palette classes or hex literals.
- Reach for `DS::Alert`, `DS::Button`, `DS::Disclosure`, `DS::Dialog`, `DS::Menu`
  and other existing primitives before making an alert, badge, button, disclosure,
  dialog or input shape.
- Draw a panel with `DS::Card` (`flush: true` when its rows pad themselves), and
  progress with `DS::ProgressBar` (a labelled linear bar, `tone:` and `size:`) or
  `DS::ProgressRing` (`fill: true` to scale with a box its caller sizes).
- If a diff contains the same hand-built shape at least twice and no DS equivalent
  exists, propose a new DS primitive before introducing the second copy.
- Use the `icon` helper from [`ApplicationHelper`](../../app/helpers/application_helper.rb),
  never `lucide_icon` directly. Raw SVG belongs only inside DS primitives.
- Use scale tokens rather than arbitrary pixel values when a scale token fits.
- Do not add new styles to `sure-design-system.css` or
  [`application.css`](../../app/assets/tailwind/application.css) without explicit permission.
- Reviewers escalate DS reuse and repeated-shape violations to close/rewrite.
  Token, icon/SVG, localization and scale violations are request-changes.

For templates, Hotwire, Stimulus and localization guidance, see the
[UI guide](ui.md).

## Tables

Render data tables with [`DS::Table`](../../app/components/DS/table.rb), not
hand-written `<table>` markup. Declare each column once; the table renders the
header and every cell with the standard padding, header style and row rules.

```erb
<%= render DS::Table.new(rows: payments) do |table| %>
  <% table.with_column(t(".date")) { |payment| l(payment.date, format: :long) } %>
  <% table.with_column(t(".amount"), numeric: true, class: "privacy-sensitive") { |payment| format_money(payment.amount) } %>
<% end %>
```

- `numeric: true` for figures (right-aligned, tabular digits, no wrapping);
  `align: :right` for other right-hand columns such as actions.
- `inset: true` when the table sits inside a card; its header row takes the
  frame's container-inset. On the page background the table is a card of its
  own.
- `sticky_header: true` for long tables.
- Pass `label:` whenever the table can scroll, including sideways on a narrow
  screen, so keyboard users can reach it.
- A column block must output markup or return a String; call `to_s` on numbers.

## Converted figures

A figure that holds an amount converted into another currency has two values,
conservative and market ([currency conversion](../specs/currency-conversion.spec.html#primary)).
Render it with [`DS::ValuePair`](../../app/components/DS/value_pair.rb), the
one part that draws the pair: the user's primary value, then the other,
smaller and in `text-secondary`, beside it with its word, market or
conservative. It wraps under the primary on a narrow row, and shows one value
when the two agree.

```erb
<%= render DS::ValuePair.new(values: group.totals, size: :sm, tag: :p, class: "justify-end text-sm font-medium privacy-sensitive") %>
```

- `values:` is `{ conservative: Money, market: Money }`: a balance sheet
  group's `totals`, `BalanceSheet#net_worth_values`, or a `MarketValued`
  column's `<column>_values`. Build one with `ExchangeRate.at_each_value`, or
  `IncomeStatement#at_each_value` for a figure an income statement works out.
- `size: :sm` beside a `text-sm` figure, `:md` (default) beside a larger one.
  `primary_class:` styles the primary figure and `primary_data:` marks it
  (a script that sizes or reads the figure takes the primary alone);
  `class:` and `data:` the pair.
- A chart plots the primary value alone; never draw a second line or label
  for the other.
- [`test/architecture/value_pair_test.rb`](../../test/architecture/value_pair_test.rb)
  fails on a view, component or helper reading a figure at a picked value
  (`*_at(:market)`, `*_money_at`, `[:market]`) or the pair's words.

## Loading skeletons

Render loading placeholders with [`DS::Skeleton`](../../app/components/DS/skeleton.rb),
not hand-rolled `bg-loader` or pulsing surface blocks
([navigation loading](../specs/navigation.spec.html#loading-skeleton-rule)).
`DS::Skeleton` builds on `bg-loader` with `motion-reduce:animate-none` and sets
`aria-hidden="true"` by default so decorative placeholders stay quiet for
assistive technology and honor reduced motion everywhere at once.

```erb
<%= render DS::Skeleton.new(variant: :card) do %>
  <%= render DS::Skeleton.new(class: "h-4 w-32") %>
  <%= render DS::Skeleton.new(variant: :row) %>
<% end %>
```

- Variants: `:line` (default, text line), `:pill` (rounded-full chip or figure),
  `:circle` (avatar or icon), `:ring` (hollow circular ring with `bg-container`
  center), `:block` (rectangular surface), `:card` (`DS::Card` shell with
  default lines or a block; supports `flush: true`), and `:row` (leading lines
  plus trailing figure, or a block).
- Pass `class:` to size a variant (`h-*`, `w-*`, `size-*`, `rounded-*`);
  `DS::Skeleton` omits its default dimension or radius when overridden so
  Tailwind utilities never collide.
- For client-mounted lazy placeholders (such as `DS::Popover`), clone a
  server-rendered `<template>` built with `DS::Skeleton` rather than building
  skeleton markup in JavaScript.
- [`test/architecture/skeleton_test.rb`](../../test/architecture/skeleton_test.rb)
  fails on hand-rolled `bg-loader` blocks or pulsing placeholder surfaces
  outside `DS::Skeleton`.

## Donut rings

Render segmented donut rings inline with [`DS::DonutRing`](../../app/components/DS/donut_ring.rb),
not hand-rolled SVG arc paths or client-side D3 rendering
([navigation loading](../specs/navigation.spec.html#loading-speed-scripts)).
`DS::DonutRing` computes the `100x100` viewBox annular arcs on the server so
every ring paints on first paint, and pairs with the lazy-loaded `donut-chart`
Stimulus controller for hover/click interactivity and inner amount fitting.

```erb
<div data-donut-chart-target="chartContainer" class="absolute inset-0 pointer-events-none">
  <%= render DS::DonutRing.new(segments: segments, segment_height: 5, segment_opacity: 0.2) %>
</div>
```

- `segments:` is an array of hashes with `:id`, `:color` (hex, `rgb()`, or CSS
  variable), and `:amount`. Zero or negative amounts are dropped; tiny positive
  slices are widened so they stay visible; `overage_segment_id:` (default
  `"overage"`) sorts first and `unused_segment_id:` (default `"unused"`) sorts
  last.
- `segment_height:` (default `3.0`) controls ring thickness in viewBox units;
  `segment_opacity:` (default `1.0`) applies alpha to non-overage, non-unused
  hex/`rgb()` colors while passing CSS variables through unchanged.
- Pair inside `[data-controller="donut-chart"] [data-donut-chart-target="chartContainer"]`.
  The controller adopts the server-rendered `svg[data-ssr="true"]` without
  importing D3 or rebuilding SVG paths in JavaScript.
- [`test/architecture/donut_ring_test.rb`](../../test/architecture/donut_ring_test.rb)
  fails on hand-rolled SVG donut rings outside `DS::DonutRing`, `donut-chart`
  views missing `DS::DonutRing`, or D3 imports in `donut_chart_controller.js`.

## Form actions

A form with one action ends in [`f.submit`](../../app/helpers/styled_form_builder.rb),
which renders a full-width primary `DS::Button` on a `styled_form_with` form. A
form with Cancel and a primary action ends in a right-aligned pair of
natural-width buttons at the default size: Cancel, then the primary action. The
variant carries the hierarchy, not the width.

```erb
<div class="flex justify-end gap-2">
  <%= render DS::Button.new(text: t(".cancel"), variant: :secondary, data: { action: "DS--dialog#close" }) %>
  <%= render DS::Button.new(text: t(".save"), type: :submit) %>
</div>
```

- Cancel takes `variant: :secondary` or `:ghost`. A Cancel that leaves the
  page is a `DS::Link` with the same variant.
- A destructive action takes `variant: :destructive` in the primary's place.
  `f.submit` is always primary, so a destructive single action is a
  `DS::Button` with `full_width: true` and `type: :submit`.
- Don't put `f.submit` in a pair: it is always full width and ignores
  `class:`. Render the primary with `type: :submit`, as above.
- Keep the default size. `size: :sm` text buttons are 28px tall, and the 44px
  coarse-pointer target only applies to icon-only buttons.
- When a [`DS::Dialog`](../../app/components/DS/dialog.rb)'s buttons don't
  submit a form, `dialog.with_action` renders this row; `cancel_action: true`
  makes a button close the dialog.
- Examples: [`budget_categories/_move_dialog`](../../app/views/budget_categories/_move_dialog.html.erb),
  [`goals/consume`](../../app/views/goals/consume.html.erb), the currencies
  dialog in [`settings/preferences/show`](../../app/views/settings/preferences/show.html.erb),
  the [bulk edit drawer](../../app/views/transactions/bulk_updates/new.html.erb)
  and the [filter popover](../../app/views/transactions/searches/_menu.html.erb).
- Amount inputs stay left-aligned, as `money_field` renders them. Right
  alignment with tabular digits is for displayed figures (`numeric: true`
  above) and for inputs inside a column of them, such as the budget grid.

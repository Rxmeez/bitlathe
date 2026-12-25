# Bitlathe Design System

The bar: a first-party Apple app from 2026. Calm, fast, legible. Every token
below is defined once in `BitlatheUI/Tokens.swift` and used everywhere.

## Source and result
The one thing a tool screen has to get across: what went in, and what came out.

* The **source** is recessed: darker than the window, no edge, a quiet label
  (`sourceTitle`), a Clear button and nothing else.
* The **result** is raised: the brightest surface, a hairline edge and a soft
  shadow, a strong label (`resultTitle`), its other forms and **Copy** on it.
* The **direction** sits between them, level with the labels: an arrow, or a
  button that turns the conversion round for tools that work both ways.
* Both sides are called what they are ("YAML", "Base64", "Every hash"), from
  the tool and its options. `PaneLabels` is the only place that decides.

One control per screen is filled with the accent: Copy. In an empty tool, where
there is nothing to copy, it is Paste.

## Spacing scale (pt)
`xxs 2 · xs 4 · sm 8 · md 12 · lg 16 · xl 24 · xxl 32 · xxxl 48`

Rules: tool content has a 16 pt gutter; controls in a bar are 8 pt apart;
sections 24 pt apart. Never use a raw number in a view.

## Corner radii
`small 6 · medium 10 · large 14 · panel 18`. Chips and rows use `small`,
notes `medium`, the source and result cards `large`, floating panels (palette,
Quick Panel) `panel`.

## Type ramp (SF Pro / SF Mono)
| Token | Font | Use |
|------|------|-----|
| `title` | `.title2.weight(.semibold)` | what an answer on the home page is |
| `resultTitle` | `.title3.weight(.semibold)` | the name of a result, empty states |
| `headline` | `.headline` | tool name, section titles in inspector/settings |
| `sourceTitle` | `.callout.weight(.medium)` | the name of a source |
| `values(longest:count:width:inWords:)` | 28, 22, 18 or 15 pt, monospaced unless it is words | short answers, as large as fits on a line; one alone may be 28 pt |
| `body` | `.body` | descriptions, option labels, values that are words |
| `caption` | `.caption` secondary | hints |
| `mono` | 13 pt monospaced | editors, values that are code (zoomable) |
| `monoSmall` | 11 pt monospaced | hex viewer |

Font zoom (⌘+ / ⌘− / ⌘0) scales `mono` and `monoSmall` between 9 and 32 pt.
Editor lines are 1.54 times the type size, with the text centred in the line.

## Colour
* Accent: system accent by default; optional Bitlathe accent `#3D7BFF` (light)
  / `#5B93FF` (dark).
* Semantic: `success` green, `warning` orange, `danger` red, always paired with
  an icon or text, never colour-only signals.
* Tool surfaces, from low to high: `Surface.source`, `Palette.window`,
  `Surface.result`. The two cards take their tint from the editor theme, so an
  editor in a card uses `EditorConfig.current.on(.source)` or `.on(.result)`.
  `Surface.plain` is the theme's own background, for editors outside a card.
* `edge` is the only line round a card and `shadow` the only shadow under one.
* Other surfaces: `raised` (hovered rows, chips), `chrome`, `glass` (ultra-thin
  material; Liquid Glass on macOS 26 via `#if` availability).
* Six editor themes shipped, each defined for light and dark appearance. Every
  code colour of the default theme reaches 4.5:1 on both cards (`SurfaceTests`).

## Lines and boxes
At most one hairline between two regions, and none where a surface already
separates them. Line numbers have no divider; they are quieter than the text.

## Materials
Sidebar and toolbar use native vibrancy (`.sidebar`, `.bar`). Palette and Quick
Panel use `.regularMaterial` and, on macOS 26, `glassEffect`. Content areas
(editors, tables) are solid.

## Motion
`fast 120 ms` for crossfades of results and toasts; `normal 200 ms` for layout
changes; chips slide in with a 24 pt offset. All animations use
`.easeOut`. When Reduce Motion is on, everything becomes an instant switch.

Nothing blinks while typing. An error is shown once it has stood for 400 ms
(`session.settledError`), laid over the card so nothing moves, with the last
good result dimmed behind it. It goes the instant the text is right. While there
is an error nothing can be copied: the old result belongs to other text.

## Tool screens
`ToolLayout` picks one of four from the tool and its options:

| Layout | For | Shape |
|--------|-----|-------|
| `document` | formatters | one card: Formatted, or Original to edit it |
| `convert` | texts, tokens, images | source beside result, gutter drags |
| `field` | a line of input | source as a field on top, result below |
| `generator` | nothing goes in | options in the source's place, Again (⌘R) |

A pasted document is shown formatted straight away; typing is never
interrupted; one that cannot be read shows its original with the error.
Header (44 pt) → options bar (36 pt, not for generators) → cards. A tool with a
view of its own replaces everything under the header, and is built from the same
cards. Register it with `ownsCopy: true` when it has a Copy button; otherwise
the header shows one.

## Components (BitlatheUI)
* `ToolHeader`: symbol, summary, favourite, more. The tool's name is in the
  window's title ("Home › JSON Formatter"), so no screen repeats it, and an
  empty state does not repeat the summary.
* `OptionBar`: up to four options in one row, as many as fit whole; the rest are
  in "More options".
* `SurfaceCard`, `CardHeader`: a card on one of the two surfaces, and its top
  row. Short of room a header drops its facts first, then the shortcuts written
  on buttons (`compactHeader`), never a control.
* `SourceCard`, `ResultCard`, `SourceResultLayout`, `DocumentScreen`: the pieces
  tool screens are made of.
* `CopyAnswerButton` (⌘↩), `ResultVariants`: Copy, and the other forms.
* `OutputContent`: picks how a result is best read (text, one large value, rows,
  facts, image, bytes, a drawing). Draws no background.
* `AnswerRows`: short answers and facts, on the home page and in cards. Values on
  their own are large and always show their Copy. Facts have their names in a
  quiet column, as wide as the longest, and show Copy on hover. The value that
  matters most stands above them. Copy turns into a tick for a moment. Text can
  be selected.
* `CodeEditor`: editor with line numbers, highlighting, errors, find bar.
  ⌘C with nothing selected copies the answer (`copyAnswer`).
* `ErrorNote`: what is wrong, a link to the place and a one-click fix; `floats`
  when laid over a card. `WarningNote`: the same shape for a result to be careful
  with.
* `EmptyState`: icon, what to paste, Paste, clickable samples.
* `Chip`, `Toast`, `SplitPane`, `StatusBadge`, `SampleChips`.

## Layout
Three columns: sidebar (220–300 pt) → tool → inspector (260–360 pt, optional).
Minimum window 900 × 600; every tool works there with nothing cut off.

## Accessibility
Every control has a label and hint. Keyboard focus order follows the visual
order, and starts in the source. Contrast ≥ 4.5:1 for text, ≥ 3:1 for UI. All
signals have text or icon.

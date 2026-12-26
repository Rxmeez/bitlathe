# Bitlathe Design System

The bar: a first-party Apple app from 2026. Calm, fast, legible. Every token
below is defined once in `BitlatheUI/Tokens.swift` and used everywhere.

## Source and result
The one thing a screen has to get across: what went in, and what came out. The
home page and the tools do it in the same way.

* While there is nothing to work on, the **source** is what the screen is for: a
  field on a quiet tone (`Palette.raised`), with what to paste and something to
  try.
* Once there is a **result** it has the room. The source folds to one line on
  top, and a click or ⌘E opens it. The result has a name in large type, **Copy**
  at the end of the same line, and nothing drawn round it.
* No arrow and no description: the order says which is which. Where a conversion
  works both ways, a quiet button beside the name turns it round.
* Both sides are called what they are ("YAML", "Base64", "Every hash"), from
  the tool and its options. `PaneLabels` is the only place that decides.

One control per screen is filled with the accent: Copy. In an empty tool, where
there is nothing to copy, it is Paste.

## Spacing scale (pt)
`xxs 2 · xs 4 · sm 8 · md 12 · lg 16 · xl 24 · xxl 32 · xxxl 48`

Rules: content has at least 24 pt at its sides; controls in a bar are 8 pt apart;
sections 24 pt apart. Never use a raw number in a view.

## Corner radii
`small 6 · medium 10 · large 14 · panel 18`. Chips and rows use `small`,
notes `medium`, the source field `large`, floating panels (palette,
Quick Panel) `panel`.

## Type ramp (SF Pro / SF Mono)
| Token | Font | Use |
|------|------|-----|
| `title` | `.title2.weight(.semibold)` | what a result is, at home and in tools; empty states |
| `resultTitle` | `.title3.weight(.semibold)` | the question a sheet or popover asks |
| `headline` | `.headline` | tool name, section titles in inspector/settings |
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
* A screen has one background, the editor theme's own (`Surface.plain`), and one
  tone on it, `raised`, for the source field, menus of choices and chips.
* `edge` is for hairlines.
* Other surfaces: `chrome`, `glass` (ultra-thin
  material; Liquid Glass on macOS 26 via `#if` availability).
* Six editor themes shipped, each defined for light and dark appearance. Every
  code colour of the default theme reaches 4.5:1 on the page and in the source
  field (`SurfaceTests`).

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
(`session.settledError`), laid over the result so nothing moves, with the last
good result dimmed behind it. It goes the instant the text is right. While there
is an error nothing can be copied: the old result belongs to other text.

## Tool screens
Every tool is a `ToolPage`: source, bar, result. `PageLayout` places the same
three views in one of three ways, so the caret and the undo history survive any
change between them:

| Way | For | Shape |
|-----|-----|-------|
| above | nearly every tool | the source on top, the result below |
| beside | generators; an open source, if you like (⌥⌘L) | options or source on the left; no options while the inspector shows them |
| in place | formatters; logs and code | the formatted text and the original take turns (⌘E); a log or code is edited where it stands, unless only a part of it shows |

How much of the source shows is `SourceShape`:

* `line`: one short line stays as it is, in larger type.
* `folded`: a pasted text, once there is a result. Something being typed never
  folds, and a mistake opens the text at the place.
* `open`: opened by hand, being typed, or up to five lines in a tool that works
  both ways, where going back and forth is the point.
* `empty`: the way in.

Esc folds a source that was opened, and then goes back. A paste over a folded
source or over a formatted result starts afresh.

The page is as wide as the home page (`PageColumn`): a column in the middle, or
the whole window for long texts, tables and drawings. A tool with a view of its
own gives `ToolPage` its result, its extra controls and a `ToolPageStyle`.

## Options
A row under the title: up to four, as many as fit whole, each with its name
before it. (Encode | Decode names itself.) The rest are in "More options". In
the popover, a generator's column and the inspector, names are on the left and
controls line up on the right, `Layout.optionControl` wide. All three are
`OptionRows`.

## Components (BitlatheUI)
* `QuietIconButton`, `QuietMenu`, `QuietButtonStyle`: secondary actions, without
  a box until the pointer is over them.
* `ChoiceMenu`: one of several, on a quiet tone. Not the system's pop-up button,
  whose coloured end competes with Copy.
* `CopyAnswerButton` (⌘↩), `MainCopyButton`: the filled button, with a tick once
  it has copied. `ResultVariants`: the other forms of a result.
* The title line drops its facts first when short of room, then the shortcuts
  written on buttons (`compactHeader`), then the other forms, never Copy.
* `OutputContent`: picks how a result is best read (text, one large value, rows,
  facts, image, bytes, a drawing). Draws no background.
* `AnswerRows`: short answers and facts, on the home page and in tools. Values on
  their own are large and always show their Copy. Facts have their names in a
  quiet column, as wide as the longest, and show Copy on hover. The value that
  matters most stands above them. Copy turns into a tick for a moment. Text can
  be selected.
* `CodeEditor`: editor with line numbers, highlighting, errors, find bar.
  ⌘C with nothing selected copies the answer (`copyAnswer`).
* `ErrorNote`: what is wrong, a link to the place and a one-click fix; `floats`
  when laid over a result. `WarningNote`: the same shape for a result to be careful
  with.
* `EmptyState`: icon, what to paste, Paste, clickable samples.
* `Chip`, `Toast`, `StatusBadge`, `SampleChips`.

## Layout
Three columns: sidebar (220–300 pt) → tool → inspector (260–360 pt, optional).
Minimum window 900 × 600; every tool works there with nothing cut off.
When both side columns would leave the tool less than `Layout.workMin`, the
inspector is put away until there is room; asked for by name, it comes and the
sidebar goes.

## Accessibility
Every control has a label and hint. Keyboard focus order follows the visual
order, and starts in the source.

**Tab** has one rule. It moves the focus: from the text to Copy, then to the
options and what else can be done, and back to the text (⇧Tab the other way;
`tabStop`). Space or Return presses, Esc goes back to the text, and anything else
typed goes to the text. Only in a source of several lines that someone has typed
or clicked into since it got its text is Tab a character of the text: it indents,
⇧Tab takes the indent away. ⌃Tab moves the focus from there as well. In a list of
choices Tab goes to the next one, and in the box it takes a completion.

**Find** (⌘F, ⌘G, ⇧⌘G) opens the standard find bar over the text on screen: the
one with the keyboard, or the largest when that is a single line. Views with a text
of their own take part through `SearchableView`. ⌘E is the source, not "Use
Selection for Find", which is in the menu without a key.

**VoiceOver** is told of what appears by itself (`announces(at:)`): the title of an
answer and the line it begins with, once the typing pauses, never at each key; of a
secret only that it is one. The row the arrows move to, in ⌘K, among the choices and
the completions, is said at once (`Announcement.post`).

Contrast ≥ 4.5:1 for text, ≥ 3:1 for UI. With **Increase Contrast** the tokens in
`Palette` go to 7:1 for text, and what only a tone tells apart (a field, the chosen
row) gets a border: `contrastEdge(_:if:)`. All
signals have text or icon.

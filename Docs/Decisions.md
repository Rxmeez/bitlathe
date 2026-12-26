# Decisions

Format: date · decision · why · consequences.

- **2026-11-12 · Build with Xcode 16.4 / macOS 15.5 SDK.** The machine has
  Xcode 16.4 (Swift 6.1.2). macOS 26 APIs (Liquid Glass, Foundation Models)
  are not in that SDK, so they are gated with `#if canImport(FoundationModels)`
  and `#if compiler(>=6.2)` + `#available(macOS 26, *)`. They compile to no-ops
  on 16.4 and light up when the project is built with Xcode 26.
- **2026-11-12 · Own `CodeEditor` on NSTextView instead of CodeEditSourceEditor/STTextView.**
  Zero dependencies, Swift 6 clean, full control over highlighting and error
  underlines; wrapped so it can be replaced. Trade-off: no code folding (listed
  as a known gap in TOOLS.md).
- **2026-11-12 · SQLite (system module) instead of SwiftData/GRDB** for history,
  favourites, usage and pipelines. SwiftData + strict concurrency is still
  rough on macOS 14 and GRDB is a large dependency for four tables.
- **2026-11-12 · JS formatters in JavaScriptCore.** Prettier 3.10.1,
  sql-formatter 15.9.0, terser 5.51.2, marked 15.0.12, mermaid 11.17.2 and
  highlight.js 11.12.0 are bundled as resources (MIT, except Terser: BSD-2-Clause and highlight.js: BSD-3-Clause; see THIRD_PARTY_NOTICES.md). Loaded lazily, one
  warmed context per bundle, no Node, no network.
- **2026-11-12 · Dropped ua-parser-js** (AGPL). User-agent parsing is our own
  regex table.
- **2026-11-12 · Dropped turndown** (needs a DOM). HTML → Markdown and HTML → JSX
  use Foundation's `XMLDocument` HTML tidy parser.
- **2026-11-12 · Brotli** uses Apple's `Compression` framework (encode and decode
  both verified on macOS 15+).
- **2026-11-12 · Declarative options.** Every tool publishes `optionFields`;
  one generic option bar and one CLI flag parser serve 90% of tools. Custom
  views are the exception, not the rule.
- **2026-11-12 · Password hashing implemented natively** (bcrypt, scrypt,
  Argon2id, BLAKE2, BLAKE3, SHA-3, Keccak) rather than via C dependencies:
  keeps the sandbox simple and the licence list short; all have test vectors.
- **2026-11-12 · Diceware uses the EFF short word list** (CC-BY 3.0, attributed
  in THIRD_PARTY_NOTICES.md).
- **2026-11-12 · Two app targets, shared sources** for Direct and App Store
  builds; `DIRECT_DISTRIBUTION` compile flag gates Sparkle and the direct CLI
  symlink installer.
- **2026-11-12 · `com.apple.security.network.client` for WebKit previews (approved by the owner).**
  Inside the App Sandbox, WKWebView's renderer stays blank without this entitlement, even for
  `loadHTMLString` with no base URL. The HTML and Markdown previews add a WKContentRuleList that blocks
  every URL except `about:`, `data:` and `blob:`, cancel all navigation except in-page anchors, and use a
  non-persistent data store. Verified: previewing HTML that references a remote stylesheet, script,
  images and an iframe opened no sockets in the app or WebKit's WebContent/Networking processes.
  Links open in the default browser only on an explicit click.
- **2026-11-13 · The on-device model lives in a helper (`bl-advisor`), and only chooses tools.** Xcode 16.4's SDK has
  no FoundationModels, but the Command Line Tools on the same Mac do (Swift 6.4, macOS 27 SDK). They cannot build the
  app (no SwiftUI macro plug-ins), so the model call is a dependency-free SwiftPM executable that `scripts/embed-cli.sh`
  builds with the Command Line Tools when Xcode's SDK lacks the framework, and with Xcode otherwise (where it reports
  "built without on-device model support" until Xcode has the SDK). The app runs it from `Contents/Helpers`.
  The model never produces a result: `SmartBox.Advisor` gives it a shortlist of at most 14 tools, and accepts back
  only a tool id from that list, option values that tool declares, and input that is a verbatim part of the
  person's text. Text that looks like a secret is never sent. Consequences: the App Store target, which does not
  embed helpers, has no model; when Xcode is upgraded the helper could be folded into the app.
- **2026-12-24 · The model helper stays running, and answers in a fixed shape.** `bl-advisor --serve` reads one JSON request per line and
  keeps a session with the instructions already read; starting a process per question cost about a second, more when cold.
  `SmartBox.Advisor.Helper` owns it: it restarts one that died, passes on cancellation, gives up after a timeout, and the helper ends
  when its stdin closes, its parent exits, or after five idle minutes. Replies use guided generation (`DynamicGenerationSchema`): first only a tool
  id from a shortlist of 8, then, in the same session, a second small question for the few tools whose options no rule could settle. Asking
  for tool and options together was slower and less accurate, because reading the options of every listed tool is most of the time. Data, time zones, counts and named options are
  found by code in the person's text; where the model must point at words, the schema only allows words that are there. A
  JSON Web Token in the text is replaced by a placeholder before anything is sent, other secrets stop the question, and recognised data is named, not quoted.
  Quality is measured, not assumed: `scripts/eval-advisor.sh` runs `scripts/advisor-corpus.txt` through the real code and model, with a held-out part.
  First run on 29 phrases written last and not tuned for: the model named the right tool for 21 of the 25 it was asked about (84 %), against 97 % on the
  phrases used while working. Expect the lower number in use, which is why a pick is always marked as a suggestion.
  Second run on 25 December, on 51 new phrases: the right tool for 36 of 44 (82 %).
- **2026-12-25 · The model suggests, and seldom answers.** A judge found that "the model answers when it should ask": a wrong answer given calmly costs more
  trust than none. Its pick is now run out of sight, and becomes the answer only when every word and number of the request is used by the tool, its
  options or its data, and the result is of the kind asked for (`SmartBoxAdvisorCheck.swift`). Any other working pick leads the choices. Beside recognised data it
  is only ever added to the things to do, and text that asks for nothing never reaches it.
  Third run, on 45 phrases and 26 quiet texts written after that change and run once: the right tool for 36 of 40 (90 %); 8 shown as the answer, all right; 27 as the
  first suggestion, 24 of them right; all quiet texts left alone; median 0.8 s, 90 % within 1.7 s, worst 6.1 s, on a busy Mac.
  Consequences: a new tool needs an entry in `SmartBoxAdvisorWords.swift` (a test says so); a change to instructions or words needs a run of the eval.
- **2026-12-25 · The words of a request suggest, conditions are said, and the whole is measured.** Where nothing can answer, the tools whose words the request
  uses come before the ones that work on any text (`SmartBoxAdvisorSuggest.swift`), with or without a model; the model's pick yields to them only when the
  request says nothing of its tool. "But not the header" or "except the nested part" is met only by an option. Otherwise the tool is a suggestion, or the data's own
  answer, with "Not done:" and those words. A pick later than two seconds gets a place above the list, so no row moves.
  `scripts/eval-advisor.sh whole:<set>` scores rules and model together, as the screen shows them. Two sets were each written first and run once; outputs were then checked by hand:

  | Unseen requests | Right first | Right among the first three | Unanswered | Confidently wrong |
  |---|---|---|---|---|
  | whole, 78 | 37 (47 %) | 26 (33 %) | 10 (13 %) | 5 (6 %) |
  | whole2, 77, after fixing what the first showed | 43 (56 %) | 24 (31 %) | 8 (10 %) | 2 (3 %) |

  All 16 requests no tool can do were left unanswered. The aim is 90 % first or suggested and at most 2 % confidently wrong, so it is close and not met. The causes found in the
  second set were fixed afterwards, and that is not measured on new requests.
- **2026-12-25 · What is not done is said, and so is what cannot be done.** `SmartBoxAdvisorLimits.swift` splits a request at its joints ("where", "with", "and", commas) and compares each part with
  the tool, its options and the data. A part nothing accounts for becomes the "Not done:" note. Words like "but not" are no longer needed. Reasons and places ("so I can test", "over here") are not parts.
  A request for something no tool does is refused in one line, with the reason where it is known, and prose never is. How the input is read (`inputBase`, a time unit) is settled by the request
  or offered as separate rows, never by the model. What a request states is handed to the tool it opens (`SmartBoxAdvisorGiven.swift`).
  Fourth set, `whole3`, 72 lines written first and run once: 18 of 18 impossible requests refused; 24 with a condition: 17 met or named by the scorer, 20 when the outputs were read, because it had looked only at the
  data's own answer in three; 11 of 12 quiet texts left alone; of 18 plain requests 13 right first, 2 among the first three, 3 unanswered. One was confidently wrong: a QR code that held "in green" as part of
  the address. That and the cron request with an exception were fixed afterwards, which is not measured on new requests.

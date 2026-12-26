# Changelog

What changed in each release of Bitlathe, newest first. The format follows [Keep a Changelog](https://keepachangelog.com),
and versions follow [Semantic Versioning](https://semver.org).

## [Unreleased]

## [0.3.0] - 2026-12-26

Seven themes, tool screens that look like the home page, undo that never loses a text, and wrong results put right.

### Added

- **Themes.** Settings > General shows seven, each as a small picture of itself: Bitlathe, Linen, Solarized, Gruvbox, Catppuccin, Nord and Dracula. A theme changes every window together, with its text, accent, warnings, comparisons and code, and has a light and a dark side, so following the system works with all of them. In `⌘K`, type `theme`, `dark` or a theme's name: each shows while you move through the rows, `↩` keeps it and `Esc` puts back what you had.
- **A pasted patch is shown like a comparison:** file by file, with what was added and removed in each, changed words marked, and new, deleted and renamed files named. Text Diff shows a patch the same way.
- **Text Diff knows what only moved.** A block that stands somewhere else is marked "Moved from line 7" in a quiet colour of its own and counted as moved, not as removed and added. The patch you copy is the same as before.
- **Logs and code are recognised.** A log has its levels coloured and shows only its errors, its warnings or what contains a text; code has its language named. Both can be edited where they stand, and have tools of their own: Log Viewer and Code Viewer.
- **Tools are found by what they are for**, and past a typing mistake: `compare two texts`, `shrink svg`, `regx`, `jsn`, in `⌘K` and in the sidebar. A guess stands under "Perhaps you mean" and never above what you typed.
- **`compare two texts` in the box** opens the Text Diff, ready for two pastes. The first `⌘V` can come straight away.
- **`⌘K` knows the app's own commands**, with their shortcuts: New Pipeline, Scratchpad, Zoom, Clipboard History and the rest of the menus.
- **A key that stands twice in a JSON object is named**, with the value most programs will read. Both stay in the text.
- **Pick from data in plain words.** With a CSV or JSON: `only rows where age > 30 as json`, `keys only`, `just name and email`. With lines: `lines containing error`, `replace foo with bar`. The title says what was picked: "2 of 3 rows, age over 30, as JSON".
- **Lists on one line are lists.** `userId, createdAt, isActive to snake case` gives three names.
- **Several answers to one question.** `5 miles in km and metres`, `4pm in tokyo and sydney`, `2 gb in mb and kb`, `#ff8800 in rgb and hsl`, `md5 and sha256 of hello`: each is shown in your order, and Copy takes them all. `180 cm in feet and inches` is one length, 5 ft 10.87 in.
- **More small questions.** `is 7919 a prime number`, `factors of 360`, `last friday of march`, `how many days in february 2028`, `how many seconds in a leap year`, `quarter past 3 plus 2 hours`, `3 business days after 2026-12-30`. Working days leave out weekends and count public holidays, and the answer says so.
- **A number by itself** (`7919`, `3.14159`) shows its factors, its hex and binary, or its rounded value and fraction.
- **`03/04/2026` can be two dates.** Your Mac's region decides which comes first, the answer says how the date was read, and the other reading is the next choice (`⌘2`).
- **HTTP responses are read.** Status with its meaning, headers as rows, and the body in its own format, also from `curl -i`, `-L` and `-v`. Headers alone are rows, and a raw request can be read or turned into cURL.
- **A regular expression by itself is explained**, with a line for a text to try it on.
- **Half a token or half a Base64 text** shows what can be read and says where it breaks off.
- **Emoji have names**, with their code points. Errors of npm, Git, the shell, curl and compilers are named, and the commonest explained.
- **Find.** `⌘F`, `⌘G` and `⇧⌘G` search the text on screen, in answers, sources, tools, comparisons and pages, however large.
- **Drop files on the home page.** A text file goes in the box, two are compared side by side, and an image opens in the image converter.
- **Every window is its own.** `⌘N` opens an empty box with its own text, way back and undo. The menus, `⌘K`, links and the Quick Panel act on the window in front.
- **VoiceOver says the answer** once you pause: its title and first line, or only that it holds a secret. It also says the row the arrows move to, in `⌘K` and among the choices.
- **Increase Contrast** gives darker text, and borders to fields and to what is chosen.
- **Two wishes give two answers**: `a uuid and a 16 char password`, `md5 of cat and a uuid`, `5 km in miles and 10 kg in pounds`.
- **Random numbers and passwords take conditions**: even, odd, primes, multiples of 5, not 7; at least 3 digits, 2 symbols or 4 capitals. Up to 100,000 IDs at once, and a note where a limit cuts in.
- **Colours can be changed**: `lighten #3b82f6 by 20%`, `#333 at 50% opacity`, `mix red and blue`. An answer about contrast says whether it passes AA or AAA.

### Changed
- **Differences you cannot see are named in a sentence:** "Changed has 2 more spaces at the start of line 2 and a space at the end of line 3".
- **Suggestions follow your words.** When the box is not sure, the tools your request speaks of come first, before the ones that work on any text, with or without the on-device model.
- **Choices stay where they are.** A pick from the model that takes longer than two seconds has its own place above the list (`↑`, `↩`). No row or number moves.
- **CSV is a table and Markdown a page**, on the home page as well. A click on a column's title sorts, and Copy CSV follows. Copy HTML copies the page.
- **Validate answers with a verdict:** "Valid JSON", or "Not valid JSON" with the place.
- **Long texts keep their colours**, however many megabytes.
- **Tool screens look like the home page.** What you paste folds to one line and the result has the room; a click or `⌘E` opens it, `Esc` folds it. No cards, arrows or descriptions.
- **Every option has a name**, in the row under the title, in the popover and beside a generator, and the controls line up. With the inspector open they show once.
- **An `.env` file is a list of names and values**, with secrets hidden, `DB_PASS` too, also in the folded source above. Copy gives the file as it is; JSON is `⌘2`.
- **One family of controls.** Menus, segments, fields and numbers in the options look alike and work from the keyboard, and every main button is the same.
- **Things line up.** Tables, filters and the line under an image start where the title does. A text beside its facts, and options beside their result, stay in the middle of a big window.
- **The diff has the same title line as the tools**, and shows its map of changes only when the texts do not fit the window.
- **A colour shows its swatch** on the home page as well.
- **One look everywhere.** The field with your text has the same tone, line and Clear on the home page's answers as in the tools, and every screen the same background. The chosen action under an answer is easy to see, and none is chosen while you look at the original.
- **A tool names its result as the home page does:** "Date and time", "Decoded token", "Permissions". The large value answers rather than repeats: `755` leads with `rwxr-xr-x`, a hex colour with `rgb()`.
- **Pictures keep their size.** A QR code or an SVG is at most 280 points and starts where the text does. A photo is never drawn larger than it is.
- **A diff in one column has one line over it**, "Original 8 lines → Changed 9 lines".
- **Times are written to the millisecond at most**, and without a point when there is nothing after it. The rows of micro- and nanoseconds have the rest.
- **One field.** What you type on the home page slides to the top and stays the same field. Screens change without lying on top of each other, and Copy tints only what was copied.
- **Every answer says what was understood.** "Password, 3 digits" stands small above the value, always in the same place.
- **Compare with another** opens the comparison at once, with the first text in place and room for the second.
- **`⌘[` goes back to the text before**, not only to the screen before.
- **A tool chosen in `⌘K` takes the text in the box along**, when it can read it.
- **A finished comparison answers to the keyboard:** `Tab` goes to Copy and the layouts, `⌘E` or typing edits the changed text. "Where should this text go?" keeps the keys to itself.
- **A mistake is shown below the text you are writing** in the formatters, so the line stays where it is.
- **A wide table shows that it goes on:** its edge fades, and an arrow leads to the next columns.
- **New ones** (`⌘R`) for dice, random numbers and placeholder text too.
- **An answer has to match its title.** If the number a tool worked with is not the one in your question, the box says it is not sure.
- **A condition is not dropped.** Any part of a request that a tool passes over ("only rows where age > 30", "comma separated", "and sum them") is named: the row says "Not done:" with those words before you choose it, and the result keeps the note. A QR code for an address holds only the address.
- **It says what it can't do.** `is github down` gets "Bitlathe works offline", `translate this into french` "Bitlathe can't translate languages", and other requests that no tool fits "No tool here does that". A hash can't be reversed, so the box offers to check a password against it.
- **A tool opens with what you said.** `replace foo with bar`, `10 random numbers between 1 and 6` and a hash to check are filled in.
- **A number that can be read two ways is offered both ways:** `hex of 101 in binary` lists "101 read as hex" and "101 read as binary".
- **Keys are named.** An AWS access key ID is called that, with a fingerprint and a comparison before anything else.
- **`bl` keeps every byte where bytes count.** Hashes, checksums, Base64 and its relatives, hex, compression, AES and the String Inspector include the newline that `echo` adds, as `shasum` does. `--out` writes the rows of a tool that answers in rows, and an option that should be a number and is none is refused.
- **`Tab` moves to Copy, the options and the rest**, and back to the text. It indents only in a source of several lines that you are writing in. `⌃Tab` always moves.
- **In a small window the inspector makes room** for the tool, so nothing is cut off.
- **The editor theme is now called Code colours** (Settings > Editor) and follows the theme. One that you chose before is kept. Inks in them that were too faint are a little stronger.
- **Settings:** light or dark, the accent colour and "Reduce motion" are in General, beside the themes. "Reset to defaults" asks first, and the tools that keep no history are grouped by kind.

### Fixed

- **`⌘Z` no longer crashes the app** after changing from one screen to another. A text that was replaced as a whole, by Clear or a sample, comes back with it.
- **No text vanishes without a way back.** `⌘Z` and `⇧⌘Z` work after a visit to a tool, after a tool was cleared, and in a comparison. The text of a window closed with `⌘W` is in the next one, or one `⌘Z` away.
- **Copy copies the thing itself.** A fake card number comes without its column's name, and answers such as "No matches" have no Copy button.
- **`⌃⌘S` shows and hides the sidebar**, and is in the View menu. `Esc` closes Find with one press.
- **A bracket is not a document.** `data["user"]["id"]` in a stack trace, code or a sentence no longer turns into "Formatted JSON". JSON is taken out of a text only when the text carries it, and what was left out, such as the time and level of a log line, is said.
- **A letter is not a table**, however many commas its lines have. Real CSV with sentences in its cells still is one.
- **"Self-signed" is a fact, not a fault.** A certificate is "Invalid" when it has expired, is not valid yet, or its signature does not match. Small remarks do not make an `.env` file invalid either, nor JSON Lines suspect.
- **"2 years 7 months ago"** is no longer "3 years ago", in every tool.
- The facts beside a token no longer repeat its payload, and a family emoji is no longer reported as hidden characters.
- **An extra clause no longer loses the request.** The part that is known is done, and the rest is named under "Not done". Words beside pasted data are treated the same way, and every format is understood before or after it: `as yaml pls {…}`.
- **No quotation marks nobody wrote** around escaped text, and slugs turn accents into plain letters unless told to keep them.
- **`sha256 of` waits for its text** instead of hashing the word "of".
- **Addresses are read as browsers read them.** `tags[]=a` no longer leaves `caf%C3%A9` undecoded or encodes it twice, names from other alphabets, IPv6, `mailto:` and `data:` are taken apart, and a name that comes twice keeps both values. One broken code (`%zz`) stays as it is and is named; everything else is decoded, also in URL Decode and in queries.
- **Text with a password or a key in it is no longer kept in the history**, nor in the clipboard history if you switched that on. Tools other than the JWT, AES and password ones used to store it like any other text. What is there already stays until you clear it in Settings › History & Privacy.
- **The colours of code.** Built-in types such as `string` and `number` look like every other type, and a raw string or one over several lines is one piece, whatever is in it.
- **The RegExp Tester's pattern, text and table share their edges**, and matches and groups have the same colours in the text as in the table.
- **Two number bases in one question.** `255 in binary and hex` answered 597: the second base was taken for the one the number is written in. Every base you name is now shown, in your order, and Copy takes them all. `255 in base 7` shows base 7.
- **Dates keep their time.** `2023-11-14 22:13:20` came out as midnight. A date without a zone is read in your own zone, and the result says so. A day that does not exist, such as 30 February, is refused.
- **The ERB, Blade and other template formatters** keep all of your code. Some of it could be replaced by a made-up tag.
- **Minifying keeps the meaning.** `.card :hover` became `.card:hover`, `calc(1px + 2px)` lost its spaces, and HTML could join two words.
- **No more crashes on the largest numbers**, in Number Base, MessagePack and CBOR, and in the box.
- The Writing Tools button of macOS no longer floats over your text, and over the tool you open next.
- Repairing JSON that was cut off keeps everything before the cut where it was. A half-written key is left out, and the note names it.
- Labels, row numbers and the examples in empty fields are dark enough to read, in light and in dark mode.
- **Argon2id and scrypt hashes are ones other programs accept.** Hashes made by earlier versions are still verified.
- **Numbers keep their digits** in Sort JSON Keys and JSON to Markdown Table. The scripts in your folder are replaced unless you changed them. A script of your own that rounds a number gets a warning.
- **Converters keep values.** YAML reads `017`, `.5` and `.inf` and merges `<<`; text that YAML would take for something else is quoted. TOML keeps its order, fractions of a second and long numbers. JSON to XML writes one root, every list and names in any script. What a format cannot hold is said in a warning.
- **.env** references see the line above them, and Compose output keeps its dollars. **JSON to types** writes Python that imports, and names each language accepts. **PHP** keys `1` and `01` stay apart. **Gzip** files joined together all come out.
- **Read as written:** `1.000,5 MB`, exact byte counts, mail headers in any charset, and accents in PDF417 and Aztec codes.
- **Cron** runs in both hours when the clocks go back, says when a schedule never runs, and says that six fields begin with seconds.
- A file that is one very long line, such as minified JSON, no longer holds up the window. 5 MB opens.
- `Tab` no longer adds spaces to an answer.
- `Esc` closes the welcome, `Return` presses the button of the Quick Panel when it has no answer, and the Window menu lists Scratchpad once.
- The Quick Panel says what is wrong with JSON that ends in a comma. Settings opens from the menu bar icon on every macOS.
- A folded pipeline step shows more of its result than a bracket.
- **Text Diff compares the exact characters**, and names a difference that cannot be seen, such as an accented letter stored in two ways.
- **cURL to code and back sends the same request**, with uploads and logins, or says what it leaves out.
- **SVG, JSX and Markdown keep what they are given:** small numbers and transforms in drawings, pages that look the same as JSX, and HTML that reads the same as Markdown.
- **SQL formatting keeps the case of names** and reads each database's own spellings. **PHP** arrays, serialized data and query strings are read by PHP's own rules.
- **Text from Windows is read line by line.** With `\r\n` at the ends of its lines, a list was one line to Line Tools and others: sorting and removing duplicates changed nothing. Results keep the line endings of the text.
- **Long numbers are compared to the last digit** when you pick rows, sort a table or lines, or query JSON. `id = 1234567890123456789` also found …788 and …790.
- **A pattern that never finishes is stopped** after five seconds and says why. An old result no longer stands beside new text while a tool works, and leaving the screen stops the work. A script with an endless loop lets go of the processor.
- **Version ranges are read as npm reads them**, with spaces after the operator (`>= 1.2.0 < 2.0.0`) and in every other form. Lines that are not versions are named instead of left out without a word.

## [0.2.0] - 2026-12-25

The home page and the tool screens were redesigned around the answer.

### Added
- **Plain English.** `give me 2 uuids`, `what time is it in tokyo`, `255 in hex`, `cron for weekdays at 9am`, `hash hello with sha256`. Rules read the request, with no model.
- **Sums and quantities.** `17% of 240`, `(12+8)*3/4`, `sqrt 144`, `0xff + 1`, `72f in celsius`, `seconds in a fortnight`, `2026 in roman numerals`, `is 2028 a leap year`, `how old is someone born 17 may 1990`. There is a Calculator, and the unit converter knows length, weight, temperature, volume, area and speed.
- **Dates and times that count from what you name.** `2 hours after 3:45pm`, `3 days after 2026-12-30`, `how many hours between 9am and 5:30pm`, `unix 1700000000 in new york`, with the clocks going forward and back.
- **Everyday sums.** `split 128.50 between 3 people`, `15% tip on 48`, `add vat to 100`, `average of 3, 4 and 8`, `total the qty column` with a CSV. `random number between 1 and 100`, `roll a dice` and `flip a coin`. Currencies need live rates, so the box says it cannot do them.
- **Nothing left out.** When part of a request would not be used, the box says it is not sure instead of answering the rest.
- **Not sure.** Text with no one answer is named for what it is ("Email address", "Stack trace, 4 lines", "Text, 34 words"), with things to do that fit it. Nothing runs until you pick one, or until the on-device model finds a tool for a request. A likely answer is marked as a guess, with "Not right?" beside it.
- **Data inside other text.** JSON in a code block, in quotes, after a label or in a log line is found and used. Two JSON documents in one paste can be compared.
- **Ways to finish a request.** Type `give me 2` and the box lists what it could become ("give me 2 uuids", "give me 2 passwords"). `⇥` takes the first, `↓` and `↩` any other; every one listed works. Tools join the list by name.
- **Back and forward** (`⌘[`, `⌘]`), **Home** (`⇧⌘H`) and **Open Clipboard in the Box** (`⇧⌘D`) in a new Go menu. `⌘K` takes requests as well as names of tools.

### Changed
- **One answer on screen.** What you typed or pasted is above it, small; `⌘E` opens it. Formatted JSON takes the place of the pasted text.
- **Formatted text can be edited where it stands.** Click into it and type. `⌘↩` copies what you see, `⌘E` formats it again, `⌘Z` goes back.
- **JSON repair keeps everything.** It mends a wrong bracket in place, reads Python tuples, lists every change and marks it in the text. What it cannot mend without losing something, it leaves alone and shows the mistake.
- **What you ask for is what you get.** `#3366ff in rgb` shows and copies the RGB value, `1.5 gb in mb` the megabytes, `cron for every weekday at 7:30am` the expression. Numbers are grouped and rounded to read and copy as plain digits. The facts few people need wait behind More.
- **Repaired JSON** says what was wrong and where: "Removed a trailing comma on line 3".
- **Tool screens** put the source on a quiet card and the result on a raised one, each named for what it is. Formatters show one document. A tool you empty goes back to the home page.
- **Text Diff is one surface.** The two panes you paste into become the comparison, and Edit turns them back into text. JSON is compared by structure, and `⌘↩` copies a patch.
- **Lists look the same everywhere.** Values, facts, errors and warnings are drawn alike on the home page and in tools. Each row has its own Copy, which turns into a tick; text in a row can be selected.
- **Half-typed JSON and XML** are called unfinished, with what is still to close, and not wrong. Red is for what is pasted, and for real mistakes once you stop typing.
- **`⌘Z` after a clear or a replace** brings back the very answer that was there, random values included.
- **The on-device model is asked less and checked more.** Only text that asks for something reaches it, never logs, code or a note. Its pick is tried out of sight. It is the answer only when it used every word of the request; otherwise it leads the suggestions, and data that was recognised keeps its own answer. "Not right?" leaves out the tool that was not right.

### Good to know

- **Look over repaired JSON.** Every change the repair makes is listed and marked. A missing bracket in one-line JSON is added at the end, which is a guess.
- Working days ("3 business days after"), "last friday of march" and "quarter past 3" are not understood yet.

## [0.1.1] - 2026-11-14

Two new visualisers: paste a GitHub Actions workflow or Kubernetes manifests and see them as a diagram.

### Added
- **GitHub Actions Visualizer.** Paste a workflow to see its triggers and jobs as a graph in the order `needs:` runs them, with each job's runner, steps and matrix. Matrices are counted the way GitHub expands them (`include`, `exclude`), and `runs-on: ${{ matrix.os }}` shows the actual runners. Cycles and unknown `needs:` are flagged.
- **Kubernetes Visualizer.** Paste manifests (several documents, or a `kubectl get -o yaml` list) to see Ingress and Gateway routes → Services → the workloads their selectors pick → ConfigMaps, Secrets, volumes, service accounts and RBAC. Anything referred to but not defined is drawn dashed, and a Service whose selector matches nothing is flagged. Secret values are never shown, only key names.
- Both open straight from the Smart Box when you paste a workflow or manifests. Click a card for its details and connections; copy the diagram as an image or as Mermaid. In `bl` and for AI agents they print a text outline.

## [0.1.0] - 2026-11-13

The first release. Bitlathe is a developer toolbox for the Mac with one idea at its centre: you paste, it works out
what you pasted and what you probably want done with it.

### The Smart Box

- **Paste anything.** JSON, JWTs, timestamps, URLs, Base64, cron, colours, curl, SQL, CSV, YAML, certificates, IP ranges and more are recognised, and the best tool runs at once. Alternatives are one key away (`⌘1`–`⌘6`); `⌘↩` copies the result.
- **Say what you want.** An instruction, then the data: `sha256 hello`, `md5 of hello`, `to yaml {…}`, `decode aGk=`, `minify {…}`, `snake_case helloWorld`, `count words in …`. Or a tool's name, then the data: `jwt eyJ…`, `qr https://…`.
- **Commands.** `3 uuid v7`, `password 24`, `lorem 2 sentences`, `now`.
- **Dates in words.** `tomorrow 9am`, `next friday`, `in 2 hours`, `3 days ago`.
- **Chains.** Base64 that hides JSON comes out decoded and formatted, in one step.
- **Fixes.** Broken JSON is offered a repair (missing commas, unclosed brackets, single quotes, `True`/`None`, text cut off half-way) that lists every change it made. JSON Lines are joined into an array. A list of lines is offered Remove duplicates and Sort.
- **Filter.** A bar under JSON results takes a path such as `$.user.id`; the keys on show are chips you can click to drill in. `⌘/` jumps there.
- **Secrets are marked.** Keys, tokens and JWTs are flagged, and never leave your Mac.
- **It learns, on your Mac only.** The action you accept most for each kind of data moves to the front, and habits you drop fade. Reset it in Settings › History & Privacy.

### Tools

- **100 tools** behind `⌘K`: format, convert, encode and decode, inspect, generate. JSON, YAML, XML, TOML, SQL, HTML, CSS, JavaScript, CSV, hashes, JWTs, certificates, cron, colours, regular expressions, diffs, QR codes and more.
- **Results beside their facts.** A parsed URL or a decoded token shows the result and the table of details side by side.
- **Menu bar Quick Panel** (`⌃⌥Space`): the clipboard, already transformed, ready to copy.
- **Pipelines** chain tools; the **Scratchpad** applies tools to selections; **user scripts** in JavaScript become tools.
- **Quick Look** previews for JSON, YAML, CSV and other developer files in Finder.

### For the command line and AI agents

- **`bl`**, a command line tool with every text tool: `bl json.format < package.json`, `pbpaste | bl detect`.
- **`bl mcp`** serves the tools to Claude Code and other agents over the Model Context Protocol, so they get exact results instead of guessing a hash or a decode.

### On-device model (optional)

- On macOS 26 and later with Apple Intelligence, the language model built into macOS can pick the tool for a request the rules do not recognise. It only chooses a tool; the tool produces the result, text that looks like a secret is never shown to it, and nothing leaves your Mac. Switch it off in Settings › Detection.

### Good to know

- Bitlathe is not notarised by Apple. The first time you open it, allow it in System Settings › Privacy & Security › Open Anyway. Updates install themselves after that.
- Everything runs locally. Bitlathe sends nothing anywhere.

[Unreleased]: https://github.com/Rxmeez/bitlathe/compare/v0.3.0...HEAD
[0.3.0]: https://github.com/Rxmeez/bitlathe/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/Rxmeez/bitlathe/compare/v0.1.1...v0.2.0
[0.1.1]: https://github.com/Rxmeez/bitlathe/compare/v0.1.0...v0.1.1
[0.1.0]: https://github.com/Rxmeez/bitlathe/releases/tag/v0.1.0

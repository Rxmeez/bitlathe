# Bitlathe

**A native macOS developer toolbox. 90 offline utilities, one fast window, one command line.**

Bitlathe opens on one box. Paste data (JSON, a JWT, a Unix timestamp, Base64, a colour, a cron expression, a curl command) and it shows the result, or ask in plain English: `give me 2 uuids`. When it does not know what something is, it says so and offers choices. Everything runs on your Mac, and nothing you paste is uploaded anywhere.

![The Smart Box decoding Base64 and formatting the JSON inside](Docs/screenshots/smart-box-dark.png)

Bitlathe is written in Swift 6 and SwiftUI for macOS 14 and later. It is not an Electron or web wrapper. Formatters such as Prettier and sql-formatter run inside the system `JavaScriptCore` engine, so there is no Node and no network.

> Status: pre-release (version 0.3.0). [TOOLS.md](TOOLS.md) lists what is done and what is not.

## A quick tour

### Paste something

The box works out what you pasted, runs the tool for it and says what it did: "Formatted JSON", "Decoded token". Data is found inside code blocks, quotes, labels and log lines. When a result is itself data, such as Base64 that hides JSON, both steps are done. The other things you can do with the text are listed underneath (⌘1 to ⌘6).

JSON with a mistake shows what is wrong and where, and offers a repair (missing commas, unclosed brackets, single quotes, `True`/`None`, text cut off half-way) that says what it changed.

![The Smart Box home page](Docs/screenshots/smart-box-home-light.png)

### Or ask

Plain English is read by rules, at once and without a model:

- `give me 2 uuids`, `password without symbols`, `10 fake users as csv`
- `what time is it in tokyo`, `tomorrow at 9am`, `how long until friday`
- `255 in hex`, `10 MB in bytes`, `what does chmod 755 mean`, `cron for weekdays at 9am`
- `sha256 hello`, `decode aGVsbG8= from base64`, `json to yaml {"name": "Ada"}`

Every word has to make sense as part of a request, so ordinary sentences are not taken for one.

![Two UUIDs, asked for in words](Docs/screenshots/smart-box-request-light.png)

### When it is not sure

A likely answer is marked as a guess ("Probably YAML"), with "Not right?" to see what else it could be. Text with no one answer is named for what it is, such as an email address or a stack trace, with a short list of things to do that fit it. If the box does not know the text at all, it says so. Nothing is run until you choose, unless the on-device model (see below) can suggest a tool.

The choices you accept most for each kind of data move to the front, and habits you have dropped fade. This is kept only on your Mac and can be reset in Settings › History & Privacy.

### Format, validate and explore JSON

Pasted JSON is shown formatted, once; ⌘E shows the original. The JSON tool also minifies and validates (JSON5 and JSONC too), filters from the bar under the result (`$.user.id`; ⌘/ goes there, and the keys on show can be clicked to drill in), and has Formatted, Tree and Original views. You can run JSONPath or jq-style queries and validate against a JSON Schema.

| Pasted in the box | In the JSON tool |
|---|---|
| ![Pasted JSON, formatted in the Smart Box](Docs/screenshots/json-light.png) | ![The JSON tool in dark mode](Docs/screenshots/json-dark.png) |

### Test regular expressions live

Live match highlighting, capture-group table, replacement preview, a plain-English explanation and a cheat sheet. Switch between ICU/PCRE and JavaScript engines.

![RegExp tester](Docs/screenshots/regex-light.png)

### Compare text and JSON

The original and the changed text sit side by side. Once both have text, the same two panes show the comparison: changed lines are aligned, changed words are marked and long unchanged parts fold away. Edit, or a double-click, turns them back into text. Side by side or unified; by word, character or whole line. Two JSON documents are compared by structure. ⌘↩ copies a patch.

![Text diff in dark mode](Docs/screenshots/diff-dark.png)

### Convert colours

HEX, RGB, HSL, HSB, HWB, CMYK, OKLCH, OKLab, Lab and Display P3, with WCAG contrast checking and generated palettes.

![Colour converter](Docs/screenshots/color-light.png)

### Debug JWTs

Decode header and payload, verify HS/RS/ES/EdDSA signatures, or encode and sign a new token.

![JWT debugger in dark mode](Docs/screenshots/jwt-dark.png)

### Search or ask from anywhere

Press <kbd>⌘K</kbd> to find a tool, an action or a recent input. A request in words works here too.

![Command palette](Docs/screenshots/palette-light.png)

### Preview Markdown, with Mermaid

GitHub-flavoured Markdown with syntax-highlighted code blocks and Mermaid diagrams, rendered offline. The HTML preview is sandboxed with JavaScript off.

### See workflows and manifests as diagrams

Paste a GitHub Actions workflow and see its triggers and jobs in the order `needs:` runs them, with each job's runner, matrix (expanded the way GitHub expands it) and steps. Paste Kubernetes manifests and see how they connect: Ingress → Service → the workloads its selector picks → the ConfigMaps, Secrets, volumes and service accounts they use, with anything referred to but not defined drawn dashed. Click a card for its details; copy the diagram as an image or as Mermaid. Secret values are never shown.

### Explore CSV

A sortable, filterable table with per-column statistics and CSV or JSON export.

![CSV viewer in dark mode](Docs/screenshots/csv-dark.png)

## Also in the app

- **Clipboard offer.** When the window comes forward and the clipboard holds something Bitlathe recognises, it offers to use it. <kbd>⇧⌘D</kbd> opens the clipboard in the box. In a tool, Smart Paste (<kbd>⌥⌘V</kbd>) goes to the tool that fits. Reading the clipboard can be switched off, and tools can be left out, in Settings › Detection.
- **Tool screens.** What went in is on a quiet card and what came out on a raised one, each named for what it is ("YAML", "JSON"). Formatters show one document. An error says what is wrong and where, with a fix when there is one. Emptying a tool goes back to the home page.
- **History, favourites and pinned inputs** per tool, stored locally. An opt-in developer clipboard history is off by default.
- **Options and history** in a side panel (<kbd>⌥⌘I</kbd>).
- **Appearance.** Seven themes for the whole app (Bitlathe, Linen, Solarized, Gruvbox, Catppuccin, Nord, Dracula), each light, dark or following the system, with code colours of your own choice, configurable font and zoom.
- **Menu bar Quick Panel.** Press <kbd>⌃⌥Space</kbd> anywhere to see the clipboard already transformed, then press Return to copy. Option-click the menu bar icon to copy straight away. It reads the clipboard the way the Smart Box does: the same order you have taught it, chained steps, typed instructions such as `sha256 hello`, and a marker when the clipboard holds a secret.
- **Pipelines.** Chain tools visually, with each step's output shown live. Pipelines can be saved, exported and run from the CLI.
- **Scratchpad.** <kbd>⌥⌘P</kbd> opens a plain editor where any text tool applies in place, to each selection.
- **User scripts.** Drop a JavaScript file in the scripts folder and it becomes a tool; ten examples ship with the app. See [Docs/Scripting.md](Docs/Scripting.md).
- **On-device model (optional).** For a request the box's rules do not understand, the language model built into macOS 26 and later can pick the tool. It chooses a tool, its options and which part of your text is the data; the tool makes the result, and the screen says the model suggested it. Text that looks like a secret is never shown to it, and nothing leaves your Mac. It needs Apple Intelligence to be on; switch it off in Settings › Detection.
- **AI agents (MCP).** `bl mcp` gives Claude Code and other agents Bitlathe's exact tools over the Model Context Protocol. See [Docs/MCP.md](Docs/MCP.md).
- **Everywhere else on the Mac.** Services menu items, `bitlathe://` links ([Docs/URLScheme.md](Docs/URLScheme.md)), Shortcuts actions, Quick Look previews for JWT, CSR, JSON and YAML files, and Raycast and Alfred integrations in `Integrations/`.

### Shortcuts

The Go and Tool menus list the commands that work everywhere. These are the ones for an answer on the home page, shown beside their buttons:

| Keys | What they do |
|---|---|
| ⌘↩ | Copy the answer. ⌘C does too when nothing is selected, and so does ↩ after a one-line request |
| ⇧⌘↩ | Put the answer in the box, to go on from there |
| ⌥↩ | Open the full tool |
| ⌘1 to ⌘6 | The other things to do with this text |
| ⌘E | Show or fold away what you pasted |
| ⌘/ | Filter a JSON result |
| esc | Clear the box. ⌘Z brings the text back |
| ⌘K | Search or ask |
| ⇧⌘H | Home, from anywhere |
| ⌘[ and ⌘] | Back and forward |

## Tools

95 tools in six categories, not counting scripts and pipelines. This list is generated from `bl list --json`; regenerate it with `.build/release/bl list --json | scripts/gen-tool-table.py`.

<details>
<summary><b>Format & validate</b> (14)</summary>

| `bl` id | Tool | What it does |
|---|---|---|
| `css.format` | CSS Formatter | Format or minify CSS |
| `erb.format` | ERB Formatter | Format HTML templates with embedded Ruby |
| `graphql.format` | GraphQL Formatter | Format GraphQL queries and schemas |
| `html.format` | HTML Formatter | Format or minify HTML |
| `js.format` | JavaScript Formatter | Format or minify JavaScript |
| `json.format` | JSON Formatter | Format, validate, minify and query JSON, JSONC and JSON5 |
| `less.format` | LESS Formatter | Format LESS |
| `scss.format` | SCSS Formatter | Format SCSS |
| `sql.format` | SQL Formatter | Format SQL for PostgreSQL, MySQL, BigQuery, Snowflake, SQLite and more |
| `text.lines` | Line Tools | Sort, dedupe, filter, reverse, trim, number, prefix, replace and join lines |
| `toml.format` | TOML Formatter | Tidy and check TOML; comments, quotes and order stay as they are |
| `ts.format` | TypeScript Formatter | Format TypeScript and TSX |
| `xml.format` | XML Formatter | Format, minify and check XML |
| `yaml.format` | YAML Formatter | Tidy and check YAML; comments, quotes and order stay as they are |

</details>

<details>
<summary><b>Converters</b> (21)</summary>

| `bl` id | Tool | What it does |
|---|---|---|
| `code.to-curl` | Code / HTTP → cURL | Build a curl command from a raw HTTP request, fetch() call, axios or Python requests snippet |
| `convert.bytesize` | Byte Size Converter | Bytes, KB/KiB, MB/MiB, GB/GiB, TB/TiB and bits — decimal and binary at once |
| `convert.json-csv` | JSON ⇄ CSV | Convert arrays of objects to CSV/TSV and back |
| `data.pick` | Pick from Data | Choose rows and columns of CSV or JSON: by a condition, sorted, the first few |
| `convert.json-plist` | JSON ⇄ Property List | Convert between JSON and XML or binary property lists |
| `convert.json-query` | JSON ⇄ Query String | Convert URL query strings to JSON and back (supports a[b]=1 and a[]=1) |
| `convert.json-toml` | JSON ⇄ TOML | Convert between JSON and TOML |
| `convert.json-xml` | JSON ⇄ XML | Convert between JSON and XML (attributes as @keys, text as #text) |
| `convert.markdown-html` | Markdown ⇄ HTML | Render GitHub-flavoured Markdown to HTML, or turn HTML back into Markdown |
| `convert.units` | Unit Converter | Time, length, weight, temperature, volume, area and speed, plus data rates and CSS px/pt/rem/em |
| `math.calc` | Calculator | Sums, percentages, tips, VAT, averages and totals, powers and roots, hex and binary operands, primes and factors, days in a month, leap years and ages |
| `convert.yaml-json` | YAML ⇄ JSON | Convert between YAML and JSON in either direction |
| `csv.viewer` | CSV Viewer | View CSV/TSV as a sortable, filterable table with column statistics |
| `curl.to-code` | cURL → Code | Turn a curl command into Swift, Python, JavaScript, Node, Go, Rust, PHP or Ruby |
| `hex.text` | Hex ⇄ Text | Convert text to hex, UTF-8 bytes, binary, decimal bytes and back |
| `html.to-jsx` | HTML → JSX | Convert HTML to React JSX (className, htmlFor, style objects, self-closing tags) |
| `json.to-code` | JSON → Code Types | Generate TypeScript, Swift, Go, Kotlin, Rust, Python, C#, Java or JSON Schema from JSON |
| `number.base` | Number Base Converter | Binary, octal, decimal, hex, base 32/36, Roman numerals and custom bases, signed and unsigned |
| `php.array-json` | PHP Array ⇄ JSON | Convert PHP array literals to JSON and back |
| `php.serialize` | PHP Serialize / Unserialize | Convert between PHP serialize() format and JSON |
| `svg.to-code` | SVG → SwiftUI / React | Convert SVG paths to a SwiftUI Shape or a React component |
| `svg.to-css` | SVG → CSS | Turn SVG into a CSS data URI, background-image or Base64 |
| `text.case` | Case Converter | camelCase, PascalCase, snake_case, kebab-case, CONSTANT_CASE, Title, Sentence, dot.case and path/case at once |

</details>

<details>
<summary><b>Encoders & decoders</b> (14)</summary>

| `bl` id | Tool | What it does |
|---|---|---|
| `base32.text` | Base32 | Base32 (RFC 4648), base32hex and Crockford encode / decode |
| `base58.text` | Base58 | Base58 (Bitcoin alphabet) encode / decode, with optional Base58Check |
| `base64.image` | Base64 Image | Encode an image to Base64 / data URI, or decode Base64 into an image preview |
| `base64.text` | Base64 String | Encode and decode Base64, including URL-safe and unpadded variants |
| `base85.text` | Base85 / Ascii85 | Ascii85 (Adobe), Z85 and RFC 1924 Base85 encode / decode |
| `binary.decode` | MessagePack / CBOR / Protobuf | Decode MessagePack, CBOR or schemaless Protobuf (hex, Base64 or raw bytes) to JSON, and encode JSON back |
| `compress.text` | Compress / Decompress | Gzip, Deflate, Zlib, Brotli, LZFSE, LZ4 and LZMA with Base64 or hex wrapping |
| `html.entities` | HTML Entities | Encode text as HTML entities (named, decimal or hex) and decode entities back |
| `punycode.idn` | Punycode / IDN | Convert internationalised domain names to xn-- Punycode and back |
| `quoted.printable` | Quoted-Printable | Encode and decode MIME quoted-printable text (and =?UTF-8?Q?…?= headers) |
| `string.escape` | String Escaper | Escape text as a literal for JSON, Swift, JavaScript, Python, Go, SQL, shell, regex, CSV, C, Java or HTML attributes |
| `text.backslash` | Backslash Escape | Escape or unescape backslash sequences (\n, \t, \", \\, \uXXXX) |
| `unicode.escape` | Unicode Escape | Convert between é, \u00e9, \u{e9}, &#233;, &#xE9;, %C3%A9, U+00E9 and \xC3\xA9 |
| `url.encode` | URL Encode / Decode | Percent-encode a component or a full URL, and decode back |

</details>

<details>
<summary><b>Inspect, preview & debug</b> (24)</summary>

| `bl` id | Tool | What it does |
|---|---|---|
| `cert.x509` | Certificate Decoder | Decode X.509 certificates, chains, CSRs and keys (PEM or DER): subject, SANs, validity, fingerprints |
| `chmod.calc` | chmod Calculator | Convert between octal (755), symbolic (rwxr-xr-x) and chmod flags, with setuid/setgid/sticky |
| `cidr.calc` | CIDR / Subnet Calculator | Network, broadcast, host range, mask and address class for IPv4 and IPv6 blocks |
| `code.view` | Code Viewer | Read code in colour, with its language named |
| `color.convert` | Colour Converter | HEX, RGB, HSL, HSB, CMYK, OKLCH, Lab and Display P3 with WCAG contrast, palettes and code output |
| `cron.parse` | Cron Parser | Explain cron expressions in plain English and list the next run times (standard, Quartz and AWS EventBridge) |
| `env.inspect` | .env Inspector | Parse and validate .env files, flag duplicates, mask secrets, and convert to JSON, Docker, shell or Kubernetes |
| `file.checksum` | File Checksum | Drop a file to get MD5, SHA-1, SHA-256, SHA-512, CRC32 and compare against an expected hash |
| `gha.visualize` | GitHub Actions Visualizer | See a workflow as a graph: triggers, jobs in dependency order, runners, matrices and steps |
| `hex.viewer` | Hex Viewer | Inspect any file or text as a hex dump with offsets, ASCII column and file-type detection |
| `html.preview` | HTML Preview | Render HTML in a sandboxed, offline web view (JavaScript off by default) |
| `http.reference` | HTTP Reference | Look up HTTP status codes, headers and methods, and read a whole response or its headers |
| `image.exif` | Image Metadata | EXIF, GPS, TIFF, IPTC and colour profile data from any image, and a copy without it |
| `jwt.debug` | JWT Debugger | Decode, explain, verify and sign JSON Web Tokens (HS, RS, PS, ES and EdDSA) |
| `k8s.visualize` | Kubernetes Visualizer | See manifests as a graph: Ingress → Service → workloads → ConfigMaps, Secrets, volumes and accounts |
| `log.view` | Log Viewer | Read a log with its levels coloured, and show only the errors or warnings |
| `markdown.preview` | Markdown Preview | GitHub-flavoured Markdown preview with syntax highlighting, task lists, tables and Mermaid diagrams |
| `mime.lookup` | MIME Type Lookup | Find the MIME type for a file extension, the extensions for a MIME type, and the UTI |
| `regex.test` | RegExp Tester | See what a regular expression matches as you type, with its groups, replacements and meaning in plain English |
| `semver.compare` | Semver Comparator | Parse, compare and sort semantic versions, and test them against npm/Cargo-style ranges |
| `ssh.fingerprint` | SSH Key Fingerprint | The fingerprint, type and size of an OpenSSH public key |
| `string.inspect` | String Inspector | Count characters, bytes, words and lines, and find what the eye misses: invisible characters, look-alikes, mixed line endings |
| `text.diff` | Text Diff | See what changed between two texts, or two JSON documents |
| `time.unix` | Unix Time Converter | Seconds, milliseconds, microseconds and nanoseconds ⇄ dates in any time zone, with relative time |
| `url.parse` | URL Parser | Break a URL into its host, path, query parameters and the rest |
| `useragent.parse` | User-Agent Parser | Identify browser, engine, OS, device and bots from a User-Agent string |

</details>

<details>
<summary><b>Generators</b> (15)</summary>

| `bl` id | Tool | What it does |
|---|---|---|
| `aes.gcm` | AES-GCM Encrypt / Decrypt | Encrypt text with a passphrase or a key, and decrypt it again |
| `barcode` | Barcode | Generate Code 128, Code 39, EAN-13, EAN-8, UPC-A, PDF417 and Aztec barcodes, or read any barcode from an image |
| `fake.data` | Fake Data Generator | Realistic test records as JSON, CSV or SQL, the same every time for the same seed |
| `gitignore.build` | .gitignore Builder | Make a .gitignore from templates for languages, frameworks, editors and systems |
| `hash.generate` | Hash Generator | MD5, SHA-1, SHA-2, SHA-3, Keccak, BLAKE2, BLAKE3, CRC32 and HMAC for text or files |
| `icon.set` | App Icon & Favicon Set | Turn one square image into .icns, .ico, favicons, or an iOS/macOS asset catalogue |
| `id.generate` | UUID / ULID / ID Generator | Generate and decode UUID v1/v3/v4/v5/v7, ULID, Nano ID and MongoDB ObjectId |
| `image.placeholder` | Placeholder Image | Generate placeholder images of any size with colours and a label, as PNG, JPEG or SVG |
| `key.generate` | Key Generator | Generate RSA, EC (P-256/384/521), Ed25519 and symmetric keys as PEM, JWK, OpenSSH or raw bytes |
| `lorem.ipsum` | Lorem Ipsum | Placeholder text: classic Latin, hipster, tech jargon or corporate, as words, sentences or paragraphs |
| `oauth.pkce` | OAuth PKCE | Generate a PKCE code verifier and S256 challenge, with state and nonce, or check a pair you have |
| `password.hash` | Password Hashing | Hash and verify passwords with bcrypt, scrypt and Argon2id |
| `qr.code` | QR Code | Make QR codes, with colours and a logo if you like, and read them from images |
| `random.number` | Random Number | Random numbers in a range, dice and coin flips, each outcome as likely as the others |
| `random.string` | Password & Random String | Cryptographically random strings, passwords, PINs, hex/Base64 tokens and diceware passphrases with a strength meter |

</details>

<details>
<summary><b>Images & media</b> (3)</summary>

| `bl` id | Tool | What it does |
|---|---|---|
| `image.convert` | Image Convert & Resize | Convert between PNG, JPEG, HEIC, WebP, TIFF, GIF and BMP, resize, compress and strip metadata |
| `ocr.text` | Text from Image (OCR) | Extract text from screenshots and photos on-device with Vision, with per-line confidence |
| `svg.optimize` | SVG Optimiser | Make an SVG smaller: drop what the editor left behind and round the numbers |

</details>

## Install

```sh
brew install --cask rxmeez/tap/bitlathe
```

Bitlathe is not notarised by Apple, so macOS blocks it the first time you open it. Click **Done** (not Move to Bin), then allow it once in **System Settings › Privacy & Security › Open Anyway**. After that it updates itself, with no more prompts. The cask also installs the `bl` command line tool.

Needs macOS 14 or later. What changed in each version is in [CHANGELOG.md](CHANGELOG.md).

## Build from source

You need macOS 14 or later, Xcode 16.4 or later, and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
git clone https://github.com/Rxmeez/bitlathe.git
cd bitlathe

make install                   # build Release and install /Applications/Bitlathe.app (your everyday copy)
make dev                       # build and launch "Bitlathe Dev" from the repo (same as scripts/run.sh)
BUILD_ONLY=1 scripts/run.sh    # build the dev app without launching it

make test                      # swift test: engine unit tests
make cli                       # build the `bl` command-line tool
```

### Everyday app and dev app

The Release configuration builds **Bitlathe** and the Debug configuration builds **Bitlathe Dev**. They are separate apps, so you can keep using the installed one while you change and test the other.

| | Bitlathe (installed) | Bitlathe Dev (repo) |
|---|---|---|
| Build | `make install` | `make dev` |
| Bundle id | `com.bitlathe.app` | `com.bitlathe.app.dev` |
| Settings, history, pipelines | its own container | its own container, starts fresh |
| Links | `bitlathe://` | `bitlathe-dev://` |
| Quick Panel / open shortcuts | ⌃⌥Space, ⌃⌥B | ⌃⌥⇧Space, ⌃⌥⇧B |
| Icon | blue | amber with a DEV badge; menu bar hammer |

Re-run `make install` whenever you want the installed copy to pick up your changes. It quits the installed app, replaces it and reopens it; your data stays. The local install is signed ad hoc, so it is built without the hardened runtime (see `scripts/install.sh`).

`make cli` builds `.build/release/bl`. Copy it onto your `PATH` if you want it everywhere, for example `cp .build/release/bl /usr/local/bin/`.

## Command line

The `bl` tool runs the same engines as the app. It reads standard input (or a file argument) and writes to standard output.

```sh
bl <tool.id> [--option value]… [file]
bl list [--json] [--category <name>]
bl detect [text]
bl <tool.id> --help
```

Real examples:

```console
$ echo '{"b":2,"a":[1,2,{"z":null}]}' | bl json.format --sortKeys true --indent 2
{
  "a": [
    1,
    2,
    {
      "z": null
    }
  ],
  "b": 2
}

$ bl base64.text --mode decode <<< "SGVsbG8="
Hello

$ echo 1700000000 | bl time.unix
Interpreted as: Unix seconds
Local (Europe/London): Tuesday, 14 November 2023 at 22:13:20 GMT
Relative: 2 years ago
ISO 8601 (UTC): 2023-11-14T22:13:20.000Z
…

$ bl id.generate --kind uuid7 --count 2
01a1d385-5e92-7032-b263-b424a09910d7
01a1d385-5e92-795d-9f14-e5e6be6ff8a1

$ echo 'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjMifQ.x' | bl detect
 98%  jwt.debug               JSON Web Token
```

The last newline of piped input is left out, except where every byte counts: `echo hi | bl hash.generate` gives what `echo hi | shasum` does.

Exit codes: 0 success, 1 tool error, 2 usage error. Options for each tool are listed by `bl <tool.id> --help`.

## Privacy

- **Everything runs on-device.** There is no account, no analytics, no telemetry and no cloud sync. Bitlathe does not send what you paste anywhere.
- **Sandboxed.** The app runs in the macOS App Sandbox with user-selected file access only.
- **One network-related entitlement, and why.** Inside the App Sandbox, WebKit's renderer stays blank unless the app holds `com.apple.security.network.client`, even for local HTML. The HTML and Markdown previews therefore carry that entitlement, and then block every request: a content rule list denies all URLs except `about:`, `data:` and `blob:`, all navigation is cancelled apart from in-page anchors, and the web view uses a non-persistent data store. Links open in your default browser only when you click them. Apart from update checks in the direct-download build, which you can turn off in Settings › General, the app makes no network requests. The decision is recorded in [Docs/Decisions.md](Docs/Decisions.md).
- **Local data.** History, favourites and usage counts live in a single SQLite file in the app's Application Support folder (inside its sandbox container). The `bl` tool shares the same file. You can disable history globally or per tool, set a retention period, and clear it, in Settings. Clipboard history is opt-in.

## Documentation

[ARCHITECTURE.md](ARCHITECTURE.md) describes how the code is organised, [Docs/DesignSystem.md](Docs/DesignSystem.md) how the app looks and why, and [Docs/Decisions.md](Docs/Decisions.md) what was decided. The rest is in [Docs](Docs).

## Licence

Bitlathe is free software, released under the [GNU General Public License v3.0](LICENSE). You may use, study, share and change it; if you distribute a changed version, it must stay under the same licence.

Third-party components keep their own licences. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## Acknowledgements

Bitlathe stands on excellent open-source work:

- [Yams](https://github.com/jpsim/Yams) (with LibYAML) and [TOMLKit](https://github.com/LebJe/TOMLKit) (with toml++) for YAML and TOML.
- [Prettier](https://prettier.io), [sql-formatter](https://github.com/sql-formatter-org/sql-formatter), [Terser](https://terser.org), [marked](https://marked.js.org), [Mermaid](https://mermaid.js.org) and [highlight.js](https://highlightjs.org), run inside JavaScriptCore.
- The [EFF short word list](https://www.eff.org/deeplinks/2016/07/new-wordlists-random-passphrases) for passphrase generation (CC BY 3.0).
- The idea of a tidy developer toolbox owes much to [DevUtils](https://devutils.com).

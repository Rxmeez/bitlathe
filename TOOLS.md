# Bitlathe — Tool checklist

Status: ✅ done · 🚧 in progress · ⬜ not started · ★ beyond DevUtils

✅ means the tool works in the app and in the CLI. Tools with a view of their own are listed at the end.

Tool IDs are stable and used by the CLI (`bl <id>`), URL scheme and Shortcuts.

## 1. Format, validate and minify
| ID | Tool | Status | Notes |
|----|------|--------|-------|
| json.format | JSON format / validate / minify | ✅ | indent, sort keys, escape non-ASCII, ★ tree view, ★ JSONPath/jq-style query, ★ JSON Schema validation, ★ JSON5/JSONC input |
| html.format | HTML format / minify | ✅ | prettier |
| css.format | CSS format / minify | ✅ | prettier + own minifier |
| js.format | JavaScript format / minify | ✅ | prettier + terser |
| ts.format | ★ TypeScript format | ✅ | prettier |
| xml.format | XML format / minify | ✅ | XMLDocument |
| scss.format | SCSS format | ✅ | prettier |
| less.format | LESS format | ✅ | prettier |
| erb.format | ERB format | ✅ | placeholder-protected HTML formatting |
| sql.format | SQL formatter | ✅ | standard, PostgreSQL, MySQL, ★ BigQuery, ★ Snowflake, ★ SQLite; keyword case |
| graphql.format | ★ GraphQL formatter | ✅ | prettier |
| yaml.format | ★ YAML formatter / validator | ✅ | Yams |
| toml.format | ★ TOML formatter | ✅ | TOMLKit |
| text.lines | Line tools | ✅ | sort (alpha/natural/numeric/length), dedupe, reverse, shuffle, trim, remove empty, prefix/suffix, number, join/split |

## 2. Data converters
| ID | Tool | Status | Notes |
|----|------|--------|-------|
| convert.yaml-json | YAML ⇄ JSON | ✅ | |
| convert.json-csv | JSON ⇄ CSV / TSV | ✅ | |
| convert.json-toml | ★ JSON ⇄ TOML | ✅ | |
| convert.json-xml | ★ JSON ⇄ XML | ✅ | |
| convert.json-plist | ★ JSON ⇄ Property List | ✅ | XML + binary plist |
| convert.json-query | ★ JSON ⇄ query string | ✅ | |
| json.to-code | JSON → code types | ✅ | TypeScript, Swift Codable, Go, Kotlin, Rust serde, Python dataclass / Pydantic, C#, Java, JSON Schema |
| php.array-json | PHP array ⇄ JSON | ✅ | |
| php.serialize | PHP serialize / unserialize | ✅ | |
| html.to-jsx | HTML → JSX | ✅ | |
| svg.to-css | SVG → CSS | ✅ | data URI + background-image |
| svg.to-code | ★ SVG → SwiftUI Path / React component | ✅ | |
| curl.to-code | cURL → code | ✅ | Swift, Python, JS fetch, Node axios, Go, Rust, PHP, Ruby |
| code.to-curl | ★ code / raw HTTP → cURL | ✅ | |
| text.case | String case converter | ✅ | all variants shown at once |
| number.base | Number base converter | ✅ | 2/8/10/16/32/36/Roman/custom, signed, bit width |
| hex.text | Hex ⇄ ASCII / ★ UTF-8 bytes / ★ binary | ✅ | |
| convert.bytesize | ★ Byte-size converter | ✅ | |
| convert.units | ★ Unit converter | ✅ | durations, length, weight, temperature, volume, area, speed, data rates, px/pt/rem/em |
| math.calc | ★ Calculator | ✅ | percentages, tips, VAT, averages, a CSV column, powers, roots, hex/binary operands, primes, factors, days in a month, leap years, age |
| csv.viewer | ★ CSV table viewer | ✅ | sort, filter, column stats |
| convert.markdown-html | ★ Markdown ⇄ HTML | ✅ | |

## 3. Encoders and decoders
| ID | Tool | Status | Notes |
|----|------|--------|-------|
| base64.text | Base64 string encode / decode | ✅ | URL-safe, no padding |
| base64.image | Base64 image encode / decode | ✅ | preview, data URI |
| url.encode | URL encode / decode | ✅ | component vs full |
| html.entities | HTML entity encode / decode | ✅ | |
| text.backslash | Backslash escape / unescape | ✅ | |
| base32.text | ★ Base32 | ✅ | |
| base58.text | ★ Base58 | ✅ | |
| base85.text | ★ Base85 / Ascii85 | ✅ | |
| compress.text | ★ Gzip / Deflate / Brotli / Zlib | ✅ | Base64 or hex wrapping |
| unicode.escape | ★ Unicode escape | ✅ | \u, &#…;, %… in every direction |
| punycode.idn | ★ Punycode / IDN | ✅ | |
| quoted.printable | ★ Quoted-printable | ✅ | |
| binary.decode | ★ MessagePack / CBOR / Protobuf → JSON | ✅ | |
| string.escape | ★ String escaping per language | ✅ | JSON, Swift, JS, Python, Go, SQL, shell, regex, CSV |

## 4. Inspect, preview and debug
| ID | Tool | Status | Notes |
|----|------|--------|-------|
| time.unix | Unix timestamp converter | ✅ | s/ms/µs/ns auto, zones, relative, ISO/RFC, ★ city strip |
| jwt.debug | JWT debugger | ✅ | ★ verify HS/RS/ES/EdDSA, ★ encode & sign |
| regex.test | RegExp tester | ✅ | ★ explanation, ★ cheat sheet, ★ test cases |
| text.diff | Text diff | ✅ | ★ JSON structural diff, ★ two files |
| string.inspect | String inspector | ✅ | |
| html.preview | HTML preview | ✅ | sandboxed, JS off |
| markdown.preview | Markdown preview | ✅ | GFM, highlighting, ★ Mermaid |
| cron.parse | Cron parser | ✅ | ★ builder, ★ Quartz, ★ EventBridge |
| color.convert | Colour converter | ✅ | ★ OKLCH, ★ P3, ★ contrast, ★ palette, ★ code output |
| cert.x509 | X.509 decoder | ✅ | ★ CSR, chain |
| ssh.fingerprint | ★ SSH key fingerprint | ✅ | |
| url.parse | URL parser | ✅ | live-rebuilding query table |
| useragent.parse | ★ User-agent parser | ✅ | |
| http.reference | ★ HTTP status / header reference | ✅ | ★ whole responses |
| mime.lookup | ★ MIME type lookup | ✅ | |
| chmod.calc | ★ chmod calculator | ✅ | |
| cidr.calc | ★ CIDR / subnet calculator | ✅ | IPv4 + IPv6 |
| semver.compare | ★ Semver comparator | ✅ | |
| env.inspect | ★ .env inspector | ✅ | |
| gha.visualize | ★ GitHub Actions visualizer | ✅ | diagram; text outline in the CLI |
| k8s.visualize | ★ Kubernetes visualizer | ✅ | diagram; text outline in the CLI |
| hex.viewer | ★ Hex viewer | ✅ | |
| log.view | ★ Log viewer | ✅ | logs and stack traces; errors and warnings counted and filtered |
| code.view | ★ Code viewer | ✅ | languages without a formatter, named and coloured |
| file.checksum | ★ File checksum | ✅ | |
| image.exif | ★ Image metadata viewer | ✅ | |

## 5. Generators
| ID | Tool | Status | Notes |
|----|------|--------|-------|
| id.generate | UUID / ULID / Nano ID / ObjectId | ✅ | v1/v3/v4/v5/★v7, decode |
| hash.generate | Hash generator | ✅ | MD5, SHA-1/2/3, Keccak, ★ BLAKE2/3, ★ CRC32, ★ HMAC, files |
| password.hash | ★ Password hashing | ✅ | bcrypt, scrypt, Argon2id |
| random.number | ★ Random number | ✅ | range, dice, coin |
| random.string | Random string / password | ✅ | ★ diceware |
| lorem.ipsum | Lorem ipsum | ✅ | classic + tech |
| qr.code | QR generator / reader | ✅ | ★ screen region |
| barcode | ★ Barcode generator / reader | ✅ | |
| fake.data | ★ Fake data generator | ✅ | |
| oauth.pkce | ★ PKCE generator | ✅ | |
| key.generate | ★ Key generation | ✅ | RSA, P-256, Ed25519 |
| aes.gcm | ★ AES-GCM encrypt / decrypt | ✅ | |
| image.placeholder | ★ Placeholder image | ✅ | |
| icon.set | ★ App icon / favicon set | ✅ | |
| gitignore.build | ★ .gitignore builder | ✅ | |

## 6. Images and media ★
| ID | Tool | Status | Notes |
|----|------|--------|-------|
| image.convert | Image convert / resize / compress | ✅ | |
| svg.optimize | SVG optimiser | ✅ | |
| ocr.text | OCR | ✅ | Vision |

## 7–8. Scratchpad, scripts, pipelines ★
| Feature | Status |
|---------|--------|
| Smart Box home (one box: detection, requests in plain English, formatting in place, choices when not sure, alternatives ⌘1–6, chaining, learns your choices on this Mac) | ✅ |
| MCP server for AI agents (`bl mcp`: detect, smart_run, run_tool, list_tools, run_pipeline; see Docs/MCP.md) | ✅ |
| Scratchpad window (⌥⌘P, autosaved; ⌘⇧P or ⌘K picker applies text tools in place to each selection or the whole document as one undo step; ⌘⇧R repeats; errors inline) | ✅ |
| User scripts (JavaScriptCore) + 10 examples | ✅ (loader, 2 s sandboxed runner, folder watch + hot reload, bookmarked folder, Settings > Scripts, 10 bundled examples; see Docs/Scripting.md) |
| Pipelines (visual chain, save, export, hotkey, CLI) | ✅ visual editor (live per-step previews, reorder, tool picker, import/export `.bitlathe-pipeline`, copy CLI command, 2 seeded examples); hotkey pending |

## App-level
| Feature | Status |
|---------|--------|
| Clipboard detection when the window comes forward, Smart Paste | ✅ |
| Tool list in the sidebar, options and history panel, choice of visible tools | ✅ |
| ⌘K: tools, actions, recent inputs and requests in words | ✅ |
| Back and forward, a tool in its own window | ✅ |
| Menu bar Quick Panel + global hotkeys | ✅ |
| Services menu | ✅ (Docs/URLScheme.md) |
| History, favourites, pinned inputs, opt-in clipboard history | ✅ |
| URL scheme | ✅ (Docs/URLScheme.md) |
| App Intents | ✅ (Run Tool, Run Tool (File), Run Pipeline, Detect, Format JSON, Decode Base64/JWT, Unix time, UUID) |
| CLI `bl` | ✅ |
| Raycast + Alfred | ✅ (`Integrations/`, through `bl`) |
| Quick Look | 🟨 preview extension: JWT, CSR, JSON, YAML verified; cert renderer present but system preview takes precedence (Docs/QuickLook.md) |
| On-device model picks a tool for requests the rules miss (macOS 26+) | ✅ direct build only |
| Settings | ✅ |
| Onboarding + icon | ✅ |
| Distribution | 🚧 direct download and Homebrew done, not notarised; App Store build not released |

## Custom views
| Tool | View |
|------|------|
| json.format | Text / collapsible tree with search, copy path & value |
| regex.test | Pattern bar, flag chips, live highlights, groups table, replace, explain, cheat sheet |
| text.diff | One surface: two panes to paste into that become the comparison. Side by side or unified, word-level highlights, folds, change navigation, JSON by structure |
| gha.visualize / k8s.visualize | Diagram; click a card for details, copy as image or Mermaid |
| csv.viewer | Sortable, filterable table, column stats, CSV/JSON export |
| html.preview / markdown.preview | Sandboxed offline WebKit preview, highlight.js, Mermaid |
| Image / file / binary tools | Drop zones, image & file cards, binary save cards |

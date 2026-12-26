import Foundation

// What the model and the shortlist know about each tool, and how data is found in a request without the model.

extension SmartBox.Advisor {

    /// How people talk about a tool, which is not how the tool is named: nobody asks for "JWT Debugger", they ask when
    /// their token expires.
    struct Entry: Sendable {
        /// One short line for the model: what you get, in the words of someone who wants it. The model reads every line
        /// each time, so some 60 characters is the most that is worth its time.
        let about: String
        /// Words that suggest the tool, for the shortlist. Endings do not matter ("expires" is "expire").
        let words: String
        /// Pairs of words that mean more together than apart.
        var phrases: [String] = []
        /// Words that settle an option without asking the model: "mode=minify" is meant by "shrink".
        var means: [String: String] = [:]
        /// Options worth a second question when no word settled them, because the default would often be wrong.
        var asks: Set<String> = []
        /// Works on ordinary words, so any words of the request may be its data. A formatter does not.
        var takesWords = false
    }

    /// Words with no meaning of their own in a request.
    static let quietWords: Set<String> = [
        "a", "an", "the", "this", "that", "these", "those", "it", "its", "it's", "to", "into", "in", "on", "of", "for", "from", "with", "as", "at", "by",
        "and", "or", "but", "if", "so", "then", "than", "me", "my", "i", "i'm", "you", "your", "we", "our", "us", "he", "she", "they", "them", "do", "does", "did",
        "is", "are", "was", "were", "be", "been", "am", "can", "could", "would", "should", "will", "won't", "can't", "don't", "doesn't", "isn't", "have", "has", "had",
        "please", "make", "give", "get", "got", "show", "want", "need", "let", "let's", "put", "take", "use", "using", "some", "something", "thing", "things", "any",
        "how", "what", "what's", "which", "who", "why", "here", "there", "just", "like", "look", "text", "string", "data", "file", "out", "up", "one", "tell", "know",
        "help", "turn", "convert", "about", "actually", "really", "also", "too",
    ]

    static let vocabulary: [String: Entry] = [
        // Format
        "json.format": Entry(about: "tidy, check or minify JSON; shows where broken JSON goes wrong", words: "onto line json pretty beautify format indent tidy clean minify smaller shrink compact squash validate valid invalid check parse error mistake typo broken wrong fix syntax lint readable read api response payload object jsonpath query messy ugly", phrases: ["one line", "single line", "easier to read", "won't parse"], means: ["mode=minify": "minify shrink smaller compact squash single whitespace strip compress crunch"]),
        "html.format": Entry(about: "tidy HTML, or minify it to make it smaller", words: "html markup tag page web beautify pretty format indent tidy minify shrink smaller compact readable messy", means: ["mode=minify": "minify shrink smaller compact squash single whitespace strip compress crunch"]),
        "css.format": Entry(about: "tidy CSS, or minify it to make it smaller", words: "css stylesheet style beautify pretty format indent tidy minify shrink smaller compact readable messy", means: ["mode=minify": "minify shrink smaller compact squash single whitespace strip compress crunch"]),
        "js.format": Entry(about: "tidy JavaScript, or minify it to make it smaller", words: "javascript js script code function uglify terser beautify pretty format indent tidy minify shrink smaller compact readable messy", means: ["mode=minify": "minify shrink smaller compact squash single whitespace strip compress crunch"]),
        "ts.format": Entry(about: "tidy TypeScript", words: "typescript ts tsx code beautify pretty format indent tidy readable messy"),
        "xml.format": Entry(about: "tidy or check XML, or minify it to make it smaller", words: "xml soap feed rss tag beautify pretty format indent tidy minify shrink smaller validate check readable messy", means: ["mode=minify": "minify shrink smaller compact squash single whitespace strip compress crunch"]),
        "scss.format": Entry(about: "tidy SCSS", words: "scss sass stylesheet beautify format tidy"),
        "less.format": Entry(about: "tidy LESS stylesheets", words: "less stylesheet beautify format tidy"),
        "erb.format": Entry(about: "tidy ERB templates", words: "erb rails ruby template beautify format tidy"),
        "sql.format": Entry(about: "tidy an SQL query", words: "sql query select join database statement postgres mysql sqlite bigquery snowflake beautify pretty format indent tidy readable messy uppercase keyword", means: ["dialect=postgresql": "postgres", "dialect=tsql": "mssql"]),
        "graphql.format": Entry(about: "tidy a GraphQL query or schema", words: "graphql gql query schema mutation beautify format tidy"),
        "yaml.format": Entry(about: "tidy or check YAML", words: "yaml yml config compose manifest beautify format indent tidy lint validate valid check error broken wrong", means: ["mode=validate": "valid validate lint"]),
        "toml.format": Entry(about: "tidy or check TOML", words: "toml cargo pyproject config beautify format tidy validate check", means: ["mode=validate": "valid validate lint"]),
        "text.lines": Entry(about: "sort, deduplicate, reverse, shuffle, number, join or split lines", words: "trim lists dupe dupes repeats order line list sort order alphabetical alphabetically ascending descending unique duplicate dedupe repeat repeated twice same double reverse backwards flip shuffle random randomise mix trim blank empty number numbered bullet prefix suffix quote join merge comma separate split row item name", phrases: ["a to z", "z to a", "only once", "one per line"], means: ["operation=dedupe": "duplicate dedupe unique once twice repeated repeat", "operation=sort": "sort alphabetical alphabetically alphabetic", "operation=reverse": "reverse backwards upside", "operation=shuffle": "shuffle random randomise randomize randomly", "operation=join": "join comma", "operation=number": "number numbered numbering"], asks: ["operation"]),
        // Convert
        "log.view": Entry(about: "read a log or stack trace, or show only its errors or warnings", words: "log logs error errors warning warnings level trace stack crash syslog server filter"),
        "code.view": Entry(about: "read code in colour, with its language named", words: "code source syntax highlight colour language program snippet indentation"),
        "convert.yaml-json": Entry(about: "YAML to JSON or JSON to YAML", words: "yaml yml json convert translate rewrite config kubernetes compose"),
        "convert.json-csv": Entry(about: "JSON to CSV, or CSV and spreadsheet rows to JSON", words: "spreadsheets json csv tsv excel spreadsheet sheet numbers table row column convert export import"),
        "convert.json-toml": Entry(about: "JSON to TOML or TOML to JSON", words: "json toml convert cargo pyproject config"),
        "convert.json-xml": Entry(about: "JSON to XML or XML to JSON", words: "json xml convert soap feed"),
        "convert.json-plist": Entry(about: "JSON to a property list or back", words: "json plist property list xcode info apple convert"),
        "convert.json-query": Entry(about: "URL query string to JSON or back", words: "query param parameter form urlencoded url json convert", phrases: ["query string"]),
        "json.to-code": Entry(about: "types, models or structs from JSON, or its JSON Schema", words: "type interface struct class model codable dataclass pydantic serde schema typescript swift go golang kotlin rust python csharp java code json generate definition declare", phrases: ["json schema"], means: ["language=go": "golang", "language=swift": "codable", "language=rust": "serde", "language=python": "dataclass pydantic", "language=csharp": "dotnet", "language=typescript": "ts"]),
        "php.array-json": Entry(about: "PHP array to JSON or back", words: "php array laravel json convert"),
        "php.serialize": Entry(about: "read or write PHP serialize() data", words: "php serialize serialise unserialize session wordpress option"),
        "html.to-jsx": Entry(about: "HTML to a React component (JSX)", words: "html jsx react component classname convert"),
        "svg.to-css": Entry(about: "SVG as a CSS background or data URI", words: "svg css background icon image inline embed uri stylesheet"),
        "svg.to-code": Entry(about: "SVG to a SwiftUI shape or a React component", words: "svg swiftui shape path react component icon vector convert", means: ["target=react": "jsx"]),
        "curl.to-code": Entry(about: "a curl command as code in Python, JavaScript, Go or Swift", words: "more curl request http api call command python javascript fetch axios node go rust php ruby swift code snippet script program", means: ["target=fetch": "javascript js browser", "target=axios": "node", "target=go": "golang"]),
        "code.to-curl": Entry(about: "a curl command from fetch(), axios or raw HTTP", words: "curl command terminal request http fetch axios shell run replay"),
        "text.case": Entry(about: "words in UPPER CASE or Title Case; a name in camelCase, snake_case", words: "rename restyle words variable function file lower slug python constant case camel camelcase pascal snake kebab constant title sentence upper uppercase lower lowercase capital capitals capitalise capitalize caps shout shouting slug hyphen hyphenated underscore dash variable name identifier rename heading url", phrases: ["all caps", "css class", "class name", "file name", "variable name", "function name", "url friendly", "web address"], means: ["target=upper": "uppercase caps shout shouting", "target=lower": "lowercase", "target=slug": "slug permalink friendly", "target=snake": "underscore underscores python ruby", "target=camel": "javascript java swift kotlin", "target=kebab": "hyphenated dashes"], asks: ["target"], takesWords: true),
        "number.base": Entry(about: "a number in hex, binary, octal and decimal", words: "binary hex hexadecimal octal decimal base radix number bit bits integer two's complement convert"),
        "hex.text": Entry(about: "text to hex or binary bytes, or hex bytes back to text", words: "hex hexadecimal byte bytes ascii utf8 binary letter character spell decode encode dump ones zeros", phrases: ["ones and zeros"], means: ["mode=decode": "decode read readable say says mean means meaning original back undo gibberish garbage unreadable really understand normal plain", "format=binary": "binary ones zeros"], takesWords: true),
        "convert.bytesize": Entry(about: "file and memory sizes in bytes, KB, MB, GB, GiB", words: "byte kilobyte megabyte gigabyte terabyte kb mb gb tb kib mib gib size storage disk memory ram big large many"),
        "convert.units": Entry(about: "length, weight, temperature, volume, speed; time in hours or days; CSS px", words: "data rates mile km kilometre metre foot inch kg kilogram pound ounce stone celsius fahrenheit litre gallon pint cup acre mph distance unit duration millisecond ms second minute hour day week long mbps rate bandwidth px pixel pt point rem em css many", takesWords: true),
        "data.pick": Entry(about: "pick rows and columns of CSV or JSON by a condition", words: "rows columns where only pick filter select condition csv json keys"),
        "csv.viewer": Entry(about: "show CSV as a table you can read, with column statistics", words: "csv tsv table column row spreadsheet excel view grid average total stat statistics readable"),
        "convert.markdown-html": Entry(about: "Markdown to HTML code or HTML to Markdown", words: "markdown md html convert readme wiki github"),
        "math.calc": Entry(about: "work out a sum: percentages, powers, roots; age from a birth date; tips, VAT, splitting a bill, averages", words: "bracket year calculate calculator sum add plus minus subtract multiply times divide divided percent percentage square root power modulo leap age birthday math maths tip vat tax split bill share average mean median total", takesWords: true),
        "random.number": Entry(about: "a random number in a range, dice, a coin flip", words: "random number dice die roll coin flip toss heads tails pick draw lottery chance luck integer range between"),
        // Encode
        "base64.text": Entry(about: "encode or decode Base64, as in a basic auth header", words: "base64 b64 encode decode gibberish garbage scrambled encoded unreadable equals mean says header basic auth hidden", means: ["mode=decode": "decode read readable say says mean means meaning original back undo gibberish garbage unreadable really understand normal plain"], takesWords: true),
        "url.encode": Entry(about: "percent-encode text for a URL, or decode %20 and the like", words: "url link percent encode decode escape query param parameter address space safe %20 20", phrases: ["safe for a url", "in a url", "in a link", "web address", "percent signs"], means: ["mode=decode": "decode read readable say says mean means meaning original back undo gibberish garbage unreadable really understand normal plain"], takesWords: true),
        "html.entities": Entry(about: "escape text for HTML (&amp; &lt;) or turn entities back", words: "html entity entities escape unescape amp lt gt nbsp quot ampersand encode decode special angle bracket page", means: ["mode=decode": "decode read readable say says mean means meaning original back undo gibberish garbage unreadable really understand normal plain rid remove"], takesWords: true),
        "text.backslash": Entry(about: "add or remove backslash escapes such as \\n and \\\"", words: "backslash slash escape unescape newline literal quote", means: ["mode=unescape": "unescape undo original remove rid"], takesWords: true),
        "base32.text": Entry(about: "encode or decode Base32", words: "base32 totp crockford encode decode", means: ["mode=decode": "decode read readable say says mean means meaning original back undo gibberish garbage unreadable really understand normal plain"], takesWords: true),
        "base58.text": Entry(about: "encode or decode Base58 (Bitcoin, IPFS)", words: "base58 bitcoin ipfs solana wallet encode decode", means: ["mode=decode": "decode read readable say says mean means meaning original back undo gibberish garbage unreadable really understand normal plain"], takesWords: true),
        "base85.text": Entry(about: "encode or decode Ascii85 / Base85", words: "base85 ascii85 z85 encode decode", means: ["mode=decode": "decode read readable say says mean means meaning original back undo gibberish garbage unreadable really understand normal plain"], takesWords: true),
        "compress.text": Entry(about: "compress to gzip or brotli bytes, or decompress them", words: "deflate compressed readable text gzip gunzip zip unzip deflate inflate zlib brotli compress decompress compressed shrink smaller squeeze", means: ["mode=decompress": "decompress uncompress unzip gunzip inflate expand unpack"], takesWords: true),
        "unicode.escape": Entry(about: "text to \\u escapes and code points, or escapes back to text", words: "unicode escape unescape codepoint emoji accent accented character symbol u00e9 u decode encode", phrases: ["code point", "code points"], means: ["mode=decode": "decode read readable say says mean means meaning original back undo gibberish garbage unreadable really understand normal plain"], takesWords: true),
        "punycode.idn": Entry(about: "international domain names to xn-- and back", words: "punycode idn domain international xn umlaut accent hostname", means: ["mode=decode": "decode read readable say says mean means meaning original back undo gibberish garbage unreadable really understand normal plain"], takesWords: true),
        "quoted.printable": Entry(about: "decode or encode quoted-printable email text (=20 =C3)", words: "quoted printable email mime mail equals subject header decode encode", means: ["mode=decode": "decode read readable say says mean means meaning original back undo gibberish garbage unreadable really understand normal plain"], takesWords: true),
        "binary.decode": Entry(about: "decode MessagePack, CBOR or Protobuf bytes to JSON", words: "messagepack msgpack cbor protobuf proto binary wire decode bytes"),
        "string.escape": Entry(about: "put backslashes before quotes, for a string in code, JSON or SQL", words: "text source shell regex escape unescape string literal quote quotes code source json sql shell bash regex python javascript swift go java paste safe safely", means: ["mode=unescape": "unescape undo original remove rid"], takesWords: true),
        // Inspect
        "time.unix": Entry(about: "when a timestamp or date is, in any time zone, how long ago", words: "was moment unix epoch timestamp date time datetime when day clock ago since until hour utc gmt iso zone timezone local now current convert expire clock human readable created", phrases: ["time zone", "how long ago", "right now", "what day"]),
        "cron.parse": Entry(about: "what a cron schedule means and when it runs next", words: "twice daily weekly nightly hourly cron crontab schedule job run fire next often recurring every midnight star asterisk quartz eventbridge when"),
        "gha.visualize": Entry(about: "a GitHub Actions workflow drawn as a graph", words: "github action workflow ci pipeline job graph diagram draw picture visualise visualize depend order"),
        "k8s.visualize": Entry(about: "Kubernetes manifests drawn as a graph", words: "kubernetes k8s manifest deployment service ingress pod helm cluster graph diagram draw picture visualise visualize"),
        "url.parse": Entry(about: "the parts of a URL: host, path and query parameters", words: "url link address host domain port path query param parameter utm break apart split piece part component inside tracking"),
        "useragent.parse": Entry(about: "which browser, system and device a user agent string is", words: "user agent browser device phone os bot crawler visitor mozilla"),
        "http.reference": Entry(about: "what an HTTP status code or header means", words: "http status code header error response 404 500 502 503 301 302 418 429 401 403 server mean means meaning cache cors etag redirect", phrases: ["status code"], takesWords: true),
        "mime.lookup": Entry(about: "the MIME type (content type) of a file extension", words: "mime content type media extension upload format", phrases: ["content type", "mime type", "file extension"], takesWords: true),
        "chmod.calc": Entry(about: "what file permissions such as 755 or rwxr-xr-x mean", words: "symbolic numeric chmod permission permissions mode rwx octal owner group execute executable writable umask unix 755 644 777 600 access"),
        "cidr.calc": Entry(about: "an IP network's range and size; is an address inside it", words: "mask whether ip address subnet cidr network range netmask mask block host broadcast inside belong within contain part ipv4 ipv6 vpc many firewall"),
        "semver.compare": Entry(about: "which version number is newer; ranges such as ^1.2.0", words: "order version release semver newer newest older oldest latest higher lower upgrade update ahead npm cargo package range caret tilde satisfy compatible compare bump"),
        "env.inspect": Entry(about: "check a .env file, or turn it into Docker or Kubernetes settings", words: "json env dotenv environment variable setting docker compose kubernetes export config", means: ["output=k8s": "kubernetes secret", "output=k8sconfig": "configmap"]),
        "jwt.debug": Entry(about: "what is inside a JSON Web Token: who it is for, when it expires", words: "claims jwt token json web bearer claim claims session login auth oauth expire expiry expired valid signature sign issuer issued user scope inside payload decode", phrases: ["access token", "id token"]),
        "cert.x509": Entry(about: "what is in a TLS certificate: names, issuer, expiry", words: "certificate cert ssl tls https x509 pem csr expire expiry expired issuer san domain chain valid"),
        "ssh.fingerprint": Entry(about: "details of an SSH public key", words: "ssh fingerprint public key authorized known host ed25519 rsa"),
        "regex.test": Entry(about: "try a regular expression on text, or explain it", words: "regex regexp regular expression pattern match matches capture group replace test find", asks: ["pattern"]),
        "text.diff": Entry(about: "compare two texts and see what changed", words: "diff difference different differ compare change changed between two both same identical equal side versus vs before after old new original edited merge spot", phrases: ["what changed", "side by side", "the same"], means: ["granularity=word": "words", "granularity=char": "character characters letter"]),
        "string.inspect": Entry(about: "count characters, words and lines; find invisible characters", words: "text odd count length long character characters letter word words line lines byte size limit tweet hidden invisible weird odd strange zero width whitespace unicode inspect many", phrases: ["how long", "how many", "word count", "character count"], means: ["view=issues": "hidden invisible weird odd strange", "view=chars": "codepoint codepoints"], takesWords: true),
        "color.convert": Entry(about: "a colour as HEX, RGB, HSL, OKLCH; contrast and shades", words: "hue saturation lightness paint color colour hex rgb hsl hsv oklch cmyk shade tint palette contrast swatch lighter darker accessible wcag tailwind"),
        "html.preview": Entry(about: "see HTML rendered as a page", words: "html preview render see page browser email view looks"),
        "markdown.preview": Entry(about: "see Markdown rendered", words: "markdown md readme preview render rendered see view look looks github mermaid"),
        // Generate
        "id.generate": Entry(about: "make unique identifiers for records: UUID, ULID, Nano ID", words: "objectid primary key decode uuid guid ulid nanoid objectid id ids identifier unique primary key database row generate new random", phrases: ["unique id", "primary key"], means: ["kind=uuid7": "time sort sorted sortable ordered order chronological", "kind=objectid": "mongo mongodb", "kind=ulid": "ulids", "mode=decode": "decode inspect"]),
        "hash.generate": Entry(about: "hash, checksum or fingerprint of a text: MD5, SHA-256, CRC32", words: "blake3 hash md5 sha sha1 sha256 sha512 sha3 blake2 blake3 crc32 hmac digest checksum fingerprint sum", takesWords: true),
        "password.hash": Entry(about: "hash a password for storage with bcrypt, scrypt or Argon2", words: "bcrypt scrypt argon2 argon2id password store storing storage database hash salt verify", takesWords: true),
        "random.string": Entry(about: "make up a new password, passphrase, PIN, API key or token", words: "random password passphrase pin secret token api key generate new strong secure login wifi account credential code digit unguessable guess", phrases: ["api key", "session secret", "signing secret"], means: ["kind=passphrase": "remember memorable memorise memorize passphrase", "kind=pin": "pin", "kind=alnum": "key token credential", "kind=base64url": "urlsafe"], asks: ["kind"]),
        "lorem.ipsum": Entry(about: "make placeholder paragraphs, sentences or words (lorem ipsum)", words: "lorem ipsum placeholder dummy filler fill latin paragraph sentence word mockup layout copy", means: ["unit=sentences": "sentence sentences", "unit=words": "word words"]),
        "qr.code": Entry(about: "a QR code, on a sticker or poster, that phones scan to open a link", words: "sticker print qr code scan scannable phone camera poster link wifi barcode square", takesWords: true),
        "barcode": Entry(about: "a barcode for a product number (EAN, UPC), for shop tills", words: "code 128 barcode ean upc code128 product label shop scan isbn", means: ["symbology=ean13": "ean isbn", "symbology=upca": "upc"], takesWords: true),
        "fake.data": Entry(about: "make up people to test with: names, emails, phone numbers", words: "addresses fake mock sample test example dummy user users customer people person record row name email address phone seed fixture made invent pretend"),
        "oauth.pkce": Entry(about: "make a PKCE code verifier and challenge for OAuth", words: "pkce oauth verifier challenge s256 login authorization"),
        "key.generate": Entry(about: "make a new SSH key, RSA or Ed25519 key pair", words: "symmetric key keypair pair rsa ec ed25519 p256 ssh private public pem jwk signing generate new", phrases: ["ssh key", "key pair", "private key"], means: ["format=ssh": "ssh", "kind=rsa4096": "rsa"]),
        "aes.gcm": Entry(about: "encrypt or decrypt text with a passphrase (AES)", words: "encrypt decrypt aes cipher passphrase secret lock unlock protect password message private", means: ["mode=decrypt": "decrypt unlock decipher"], takesWords: true),
        "image.placeholder": Entry(about: "a blank placeholder picture of a given size", words: "placeholder image picture blank dummy box size width height banner thumbnail grey"),
        "gitignore.build": Entry(about: "a .gitignore file for a language or framework", words: "gitignore git ignore commit repo repository node python swift", takesWords: true),
        "svg.optimize": Entry(about: "make an SVG file smaller", words: "svg optimise optimize shrink smaller minify clean icon vector compress figma export"),
    ]

    // MARK: - Titles

    /// What the answer is called, in the words the rules use for the same thing: "5 passwords, 24 characters", "SHA-256 of
    /// “hello”". `title` is the short form for the row of alternatives; nil is the tool's own name.
    static func titles(_ tool: AnyTool, _ options: OptionValues, input: String, second: String? = nil) -> (title: String?, headline: String?) {
        func option(_ key: String) -> String { (options[key] ?? tool.optionFields.first { $0.key == key }?.defaultValue)?.stringValue ?? "" }
        func label(_ key: String) -> String {
            switch tool.optionFields.first(where: { $0.key == key })?.kind {
            case .segmented(let c)?, .picker(let c)?: c.first { $0.value == option(key) }?.label ?? option(key)
            default: option(key)
            }
        }
        func many(_ n: Int, _ one: String, _ more: String? = nil) -> String { n == 1 ? one : "\(n) \(more ?? one + "s")" }
        let n = Int(option("count")) ?? 1, data = input.trimmingCharacters(in: .whitespacesAndNewlines), quoted = SmartBox.quote(data)
        let isShort = data.count <= 40 && !data.hasNewline

        switch tool.id {
        case "id.generate" where option("mode") != "decode":
            let kind = option("kind"), isUUID = kind.hasPrefix("uuid")
            let name = isUUID ? "UUID" : ["ulid": "ULID", "nanoid": "Nano ID", "objectid": "ObjectId"][kind] ?? "Identifier"
            return (isUUID ? "UUID v\(kind.dropFirst(4))" : name, many(n, name) + (isUUID ? ", version \(kind.dropFirst(4))" : ""))
        case "random.string":
            switch option("kind") {
            case "passphrase": return ("Passphrase", many(n, "Passphrase", "passphrases") + ", \(option("words")) words")
            case "pin": return ("PIN", many(n, "PIN") + ", \(options["length"] == nil ? "6" : option("length")) digits")
            case "password": return ("Password", many(n, "Password", "passwords") + ", \(option("length")) characters")
            case "alnum": return ("Random string", many(n, "Random string", "random strings") + ", \(option("length")) characters")
            case let kind:
                let name = kind == "hex" ? "Random hex" : "Random Base64"
                return (name, (n == 1 ? name : "\(n) × \(name)") + ", \(option("bytes")) bytes")
            }
        case "fake.data": return ("Fake data", many(n, "Fake record", "fake records"))
        case "lorem.ipsum":
            let unit = option("unit")
            return ("Lorem ipsum", "Placeholder text, \(n) \(n == 1 ? String(unit.dropLast()) : unit)")
        case "key.generate": return ("New key", option("format") == "ssh" ? "SSH key pair, \(label("kind"))" : "New key, \(label("kind"))")
        case "oauth.pkce": return ("PKCE pair", "PKCE verifier and challenge")
        case "gitignore.build": return (".gitignore", data.split(separator: " ").count <= 2 ? ".gitignore for \(data)" : ".gitignore")
        case "image.placeholder": return ("Placeholder image", isShort ? "Placeholder image, \(data.replacingOccurrences(of: "x", with: " × "))" : nil)
        case "hash.generate":
            return option("algorithm") == "all" ? ("All hashes", "Hashes of \(quoted)") : (label("algorithm"), "\(label("algorithm")) of \(quoted)")
        case "password.hash": return (label("algorithm"), "\(label("algorithm")) hash of \(quoted)")
        case "string.inspect": return ("Count", isShort ? "Counts for \(quoted)" : "Text details")
        case "text.case":
            if option("target") == "all" { return ("Change case", "\(quoted) in every case") }
            let style = ["upper": "Uppercase", "lower": "Lowercase", "slug": "URL slug", "title": "Title Case", "sentence": "Sentence case"][option("target")]
            return (label("target"), style ?? label("target"))
        case "text.lines":
            let done = ["sort": "Sorted lines", "dedupe": "Without duplicate lines", "reverse": "Lines in reverse order", "shuffle": "Shuffled lines", "number": "Numbered lines", "trim": "Trimmed lines",
                        "join": "On one line", "split": "One per line"][option("operation")]
            return (label("operation"), done ?? "\(label("operation")) lines")
        case "string.escape": return (nil, option("mode") == "unescape" ? "Unescaped from \(label("language"))" : "Escaped for \(label("language"))")
        case "qr.code": return ("QR code", "QR code for \(quoted)")
        case "barcode": return ("Barcode", "Barcode for \(quoted)")
        case "time.unix":
            let place = options["timeZone"].flatMap { $0.stringValue.split(separator: "/").last }.map { $0.replacingOccurrences(of: "_", with: " ") }
            if data == "now" { return (place.map { "Time in \($0)" } ?? "Current time", place.map { "Time in \($0)" } ?? "Current time") }
            return (place.map { "Time in \($0)" } ?? "Date & time", isShort ? place.map { "\(data) in \($0)" } ?? "\(data) as a date" : "Date and time")
        case "color.convert" where isShort: return ("Colour", "Colour \(data)")
        case "cron.parse" where isShort: return ("Cron schedule", "What \(data) means")
        case "chmod.calc" where isShort: return ("Permissions", "Permissions \(data)")
        case "http.reference" where isShort: return data.allSatisfy(\.isNumber) ? ("HTTP status", "HTTP status \(data)") : ("HTTP header", "The \(data) header")
        case "mime.lookup" where isShort: return ("MIME type", data.contains("/") ? "Files of type \(data)" : "MIME type of \(data)")
        case "cidr.calc" where isShort:
            let sides = data.components(separatedBy: " in ")
            return ("Subnet", sides.count == 2 ? "Is \(sides[0]) in \(sides[1])?" : data.contains("/") ? "Subnet \(data)" : "Address \(data)")
        case "semver.compare":
            let versions = data.split(whereSeparator: \.isLineBreak)
            return ("Versions", versions.count == 1 ? "Version \(data)" : versions.count == 2 ? "\(versions[0]) and \(versions[1]) compared" : "\(versions.count) versions, in order")
        case "convert.bytesize" where isShort: return ("Size", "\(data) in other units")
        case "convert.units" where isShort: return ("Units", "\(data) in other units")
        case "number.base" where isShort: return ("Number bases", "\(data) in every base")
        case "json.to-code": return ("Types", "\(label("language")) types")
        case "curl.to-code": return ("Code", "Request in \(label("target"))")
        case "text.diff": return ("Compare", "Changes")
        case "regex.test":
            let from = option("pattern"), to = option("replacement")
            guard !from.isEmpty, !to.isEmpty else { return ("Matches", "Matches") }
            return ("Replaced", "“\(Given.plain(from))” replaced with “\(Given.plain(to))”")
        default: break
        }
        // "YAML ⇄ JSON" works both ways: say which way it went.
        let sides = tool.name.components(separatedBy: " ⇄ ")
        if sides.count == 2, sides.contains("JSON"), let other = sides.first(where: { $0 != "JSON" }) {
            let target = Detect.looksLikeJSON(data) ? other : "JSON"
            return ("To \(target)", "Converted to \(target)")
        }
        if tool.category == .encode, let mode = options["mode"]?.stringValue, ["decode", "encode"].contains(mode) {
            return (nil, SmartBox.headline(tool, options: options) ?? (mode == "decode" ? "Decoded \(tool.name)" : "Encoded as \(tool.name)"))
        }
        return (nil, SmartBox.headline(tool, options: options))
    }

    /// Time zones by the names people use.
    enum Places {
        private static let common: [String: String] = [
            "san francisco": "America/Los_Angeles", "seattle": "America/Los_Angeles", "california": "America/Los_Angeles", "la": "America/Los_Angeles",
            "boston": "America/New_York", "washington": "America/New_York", "miami": "America/New_York", "atlanta": "America/New_York", "nyc": "America/New_York",
            "austin": "America/Chicago", "dallas": "America/Chicago", "houston": "America/Chicago", "texas": "America/Chicago", "montreal": "America/Toronto",
            "delhi": "Asia/Kolkata", "mumbai": "Asia/Kolkata", "bangalore": "Asia/Kolkata", "india": "Asia/Kolkata", "beijing": "Asia/Shanghai",
            "china": "Asia/Shanghai", "shenzhen": "Asia/Shanghai", "osaka": "Asia/Tokyo", "japan": "Asia/Tokyo", "korea": "Asia/Seoul",
            "munich": "Europe/Berlin", "hamburg": "Europe/Berlin", "frankfurt": "Europe/Berlin", "germany": "Europe/Berlin", "france": "Europe/Paris",
            "barcelona": "Europe/Madrid", "spain": "Europe/Madrid", "milan": "Europe/Rome", "italy": "Europe/Rome", "geneva": "Europe/Zurich",
            "manchester": "Europe/London", "edinburgh": "Europe/London", "england": "Europe/London", "uk": "Europe/London", "tel aviv": "Asia/Jerusalem",
            "rio": "America/Sao_Paulo", "brazil": "America/Sao_Paulo", "canberra": "Australia/Sydney", "wellington": "Pacific/Auckland",
            "utc": "UTC", "gmt": "GMT", "pst": "America/Los_Angeles", "pdt": "America/Los_Angeles", "est": "America/New_York", "edt": "America/New_York",
            "cet": "Europe/Paris", "cest": "Europe/Paris", "bst": "Europe/London", "jst": "Asia/Tokyo",
        ]
        /// "new york" → America/New_York, for every city the system knows.
        private static let cities: [String: String] = {
            var all: [String: String] = [:]
            for id in TimeZone.knownTimeZoneIdentifiers.sorted() where id.contains("/") {
                guard let city = id.split(separator: "/").last else { continue }
                all[city.replacingOccurrences(of: "_", with: " ").lowercased()] = id
            }
            return all.merging(common) { _, chosen in chosen }
        }()

        static func zone(named name: String) -> String? {
            let wanted = name.trimmingCharacters(in: .whitespaces)
            guard !wanted.isEmpty else { return nil }
            if TimeZone.knownTimeZoneIdentifiers.contains(wanted) || wanted == "UTC" || wanted == "GMT" { return wanted }
            return cities[(wanted.split(separator: "/").last.map(String.init) ?? wanted).replacingOccurrences(of: "_", with: " ").lowercased()]
        }

        /// The place named in a request, looking at pairs of words first ("new york").
        static func zone(in request: String) -> String? {
            let words = SmartBox.Advisor.tokens(request)
            for pair in zip(words, words.dropFirst()) { if let z = cities[pair.0 + " " + pair.1] { return z } }
            // Short ones ("la", "est") are also ordinary words elsewhere: only after "in", "to" or as the last word.
            for (i, w) in words.enumerated() {
                guard let z = cities[w] else { continue }
                if w.count > 3 || ["utc", "gmt"].contains(w) || i == words.count - 1 || (i > 0 && ["in", "to", "for"].contains(words[i - 1])) { return z }
            }
            return nil
        }
    }

    // MARK: - Finding the data

    /// Finds the data in a request by its looks (an address, a version, a timestamp, quoted text), before and without
    /// the model: it says which tools could work on it, and saves the model from copying it out.
    struct Finder: Sendable {
        typealias Advisor = SmartBox.Advisor
        let request: String
        let body: String
        /// Tool id → how well some data in the text suits it, 0…1.
        private(set) var fits: [String: Double] = [:]
        private(set) var bodyDetections: [DetectionResult] = []
        /// Pieces of the request by kind, in the order they appear.
        private var pieces: [(kind: Look, text: String)] = []

        struct Look: Sendable, Equatable {
            let pattern: String
            let tools: [String]
            /// What the model is told it is; nil when the looks say too little.
            var name: String?
        }

        /// Most telling first: once a piece of the request is taken, later patterns do not look at it again.
        static let looks: [Look] = [
            Look(pattern: "\\beyJ[\\w-]+\\.[\\w-]+\\.[\\w-]*", tools: ["jwt.debug"]),
            Look(pattern: "\\bcurl\\s.+$", tools: ["curl.to-code"]),
            Look(pattern: "(?:[.#][A-Za-z][\\w-]*|\\b(?:body|html|div|p|a|ul|li|h[1-6]|span|button|input|table|td|th|img|nav|main|section))\\s*\\{[^{}\"]*:[^{}\"]*\\}", tools: ["css.format"], name: "CSS"),
            Look(pattern: "\\{.*\\}|\\[.*[\\]}]", tools: ["json.format", "json.to-code", "convert.yaml-json", "convert.json-csv", "convert.json-xml", "convert.json-toml"], name: "JSON"),
            Look(pattern: "<svg.*</svg>", tools: ["svg.optimize", "svg.to-css", "svg.to-code"], name: "an SVG picture"),
            Look(pattern: "<[A-Za-z!/].*>", tools: ["html.format", "xml.format", "html.to-jsx", "html.entities", "html.preview", "convert.markdown-html"], name: "HTML or XML"),
            Look(pattern: "\\b[a-z][a-z0-9+.-]*://[^\\s\"'“”]+", tools: ["url.parse", "url.encode", "qr.code"], name: "a web address"),
            // A web address without its scheme ("example.com/menu"), but not the end of an email address or a file name.
            Look(pattern: "(?<![\\w@./-])(?:[a-z0-9-]+\\.)+(?:com|org|net|edu|gov|io|dev|app|ai|co|me|info|eu|uk|de|fr|nl|ca|au)(?![\\w@.-]\\w)(?:/[^\\s\"'“”]*)?", tools: ["qr.code"], name: "a web address"),
            Look(pattern: "\\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\\b", tools: ["id.generate"], name: "a UUID"),
            Look(pattern: "(?<![\\w*])(?:[\\d*?/,-]+\\s+){4}[\\d*?/,A-Z-]+(?![\\w.])", tools: ["cron.parse"], name: "a cron schedule"),
            Look(pattern: "\\b\\d{1,3}(?:\\.\\d{1,3}){3}/\\d{1,2}\\b|\\b[0-9a-fA-F:]*::[0-9a-fA-F:]*/\\d{1,3}", tools: ["cidr.calc"], name: "an IP network"),
            Look(pattern: "\\b\\d{1,3}(?:\\.\\d{1,3}){3}\\b", tools: ["cidr.calc"], name: "an IP address"),
            Look(pattern: "\\bv?\\d+\\.\\d+\\.\\d+(?:-[0-9A-Za-z.-]*[0-9A-Za-z])?\\b", tools: ["semver.compare"], name: "a version number"),
            Look(pattern: "#(?:[0-9a-fA-F]{8}|[0-9a-fA-F]{6}|[0-9a-fA-F]{3,4})\\b|\\b(?:rgb|rgba|hsl|hsla|hsb|oklch|lab|cmyk)\\([^)]*\\)", tools: ["color.convert"], name: "a colour"),
            Look(pattern: "\\b\\d{4}-\\d{2}-\\d{2}(?:[T ]\\d{2}:\\d{2}(?::\\d{2}(?:\\.\\d+)?)?(?:Z|[+-]\\d{2}:?\\d{2})?)?", tools: ["time.unix"], name: "a date"),
            Look(pattern: "\\b\\d+(?:\\.\\d+)?\\s?(?:bytes|[kKmMgGtTpP]i?[bB])\\b", tools: ["convert.bytesize"], name: "a size in bytes"),
            Look(pattern: "\\b\\d+(?:\\.\\d+)?\\s?(?:ms|milliseconds?|s|secs?|seconds?|mins?|minutes?|hours?|hrs?|days?|weeks?|px|pt|rem|em|[kKmMgG]bps|celsius|fahrenheit|km|kilomet(?:re|er)s?|miles?|kg|kilograms?|pounds?|lbs?|ounces?|lit(?:re|er)s?|gallons?|feet|inch(?:es)?|mph)\\b", tools: ["convert.units"], name: "a quantity with a unit"),
            Look(pattern: "\\b\\d{9,19}\\b", tools: ["time.unix", "number.base"], name: "a timestamp or a long number"),
            Look(pattern: "\\b\\d{2,4}\\s?[x×]\\s?\\d{2,4}\\b", tools: ["image.placeholder"], name: "a picture size"),
            Look(pattern: "\\b0[xX][0-9a-fA-F]+\\b|\\b0b[01]+\\b|\\b0o[0-7]+\\b|\\b[01]{4,7}\\b", tools: ["number.base"], name: "a hex or binary number"),
            Look(pattern: "\\b[01]{8,}\\b", tools: ["number.base", "hex.text"], name: "a binary number"),
            Look(pattern: "\\b(?:[0-9a-fA-F]{2}[ :]){2,}[0-9a-fA-F]{2}\\b", tools: ["hex.text"], name: "hex bytes"),
            Look(pattern: "[r-][w-][xsS-][r-][w-][xsS-][r-][w-][xtT-]", tools: ["chmod.calc"], name: "file permissions"),
            Look(pattern: "\\b(?:application|audio|font|image|model|text|video|multipart)/[\\w.+-]+", tools: ["mime.lookup"], name: "a MIME type"),
            Look(pattern: "(?<![\\w])\\.[a-z][a-z0-9]{1,6}\\b", tools: ["mime.lookup"]),
            Look(pattern: "\\S*(?:%[0-9A-Fa-f]{2})\\S*", tools: ["url.encode"], name: "percent-encoded text"),
            Look(pattern: "\\S*&(?:[a-z]+|#\\d+);\\S*", tools: ["html.entities"], name: "HTML entities"),
            Look(pattern: "\\S*\\\\u[0-9A-Fa-f]{4}\\S*", tools: ["unicode.escape", "text.backslash"]),
            Look(pattern: "\\b[^\\s.]*xn--[^\\s]+", tools: ["punycode.idn"], name: "an encoded domain name"),
            Look(pattern: "\\b(?=[A-Za-z0-9+/_-]*[0-9A-Z])(?=[A-Za-z0-9+/_-]*[a-z])[A-Za-z0-9+/_-]{10,}={0,2}(?![\\w=])|\\b[A-Za-z0-9+/]{6,}={1,2}(?!\\w)", tools: ["base64.text"], name: "text that may be Base64"),
            Look(pattern: "\\b[a-z]+(?:[A-Z][a-z0-9]+)+\\b|\\b[A-Za-z0-9]+(?:_[A-Za-z0-9]+)+\\b", tools: ["text.case"], name: "a name as used in code"),
            Look(pattern: "\\b[0-7]{3,4}\\b", tools: ["chmod.calc", "http.reference", "number.base"]),
            Look(pattern: "\\b\\d+\\b", tools: ["number.base", "http.reference"]),
        ]
        /// How many of the looks are whole documents (a token, a command, CSS, JSON, markup).
        private static let documentLooks = 6
        private static let regexes: [(Look, NSRegularExpression)] = looks.compactMap { look in (try? NSRegularExpression(pattern: look.pattern)).map { (look, $0) } }
        private static let quoted = try? NSRegularExpression(pattern: "\"([^\"]+)\"|“([^”]+)”|`([^`]+)`|(?<!\\w)'([^']+)'(?!\\w)|‘([^’]+)’")
        private static let spoken = try? NSRegularExpression(pattern: "\\bthe word ([\\p{L}\\d_-]+)")
        private static let quote = Look(pattern: "quoted", tools: [])

        init(request: String, body: String, tools: [AnyTool]) {
            self.request = request
            self.body = body
            pieces = Self.pieces(in: request)
            for (i, piece) in pieces.enumerated() {
                for id in piece.kind.tools { fits[id] = max(fits[id] ?? 0, i == 0 ? 0.9 : 0.8) }
            }
            // What the tools themselves make of quoted text, or of whatever follows a colon.
            let whole = pieces.first { $0.kind == Self.quote }?.text ?? afterColon
            for text in [whole, pieces.first { $0.text.count >= 12 }?.text].compactMap({ $0 }) {
                for r in DetectionEngine.detect(text, tools: tools).results.prefix(4) { fits[r.tool.id] = max(fits[r.tool.id] ?? 0, r.score.confidence * 0.8) }
            }
            guard !body.isEmpty else { return }
            bodyDetections = DetectionEngine.detect(body, tools: tools).results
            for r in bodyDetections.prefix(6) { fits[r.tool.id] = max(fits[r.tool.id] ?? 0, r.score.confidence) }
            if SmartBox.looksLikeBrokenJSON(body) { fits["json.format"] = max(fits["json.format"] ?? 0, 0.9) }
            if SmartBox.listFacts(body) != nil { fits["text.lines"] = max(fits["text.lines"] ?? 0, 0.6) }
            if halves != nil { fits["text.diff"] = max(fits["text.diff"] ?? 0, 0.4) }
            // Addresses and versions underneath, too few or too mixed for the tools' own detection.
            for piece in Self.pieces(in: String(body.prefix(400))) where ["cidr.calc", "semver.compare"].contains(piece.kind.tools.first) {
                for id in piece.kind.tools { fits[id] = max(fits[id] ?? 0, 0.6) }
            }
        }

        /// "caf%C3%A9", "&eacute;": looks like what this tool makes, as a whole.
        static func isEncoded(_ data: String, for id: String) -> Bool {
            guard ["url.encode", "html.entities", "unicode.escape", "punycode.idn"].contains(id) else { return false }
            return pieces(in: data).contains { $0.kind != Self.quote && $0.kind.tools.first == id && $0.kind.name != "a web address" }
        }

        /// The request with the data taken out: only the words around it.
        static func withoutPieces(_ s: String) -> String {
            pieces(in: s).reduce(s) { $0.replacingOccurrences(of: $1.text, with: "") }
        }

        /// What the data in the request is, for the model: "a web address and a colour".
        var named: String? {
            var seen = Set<String>()
            let names = pieces.compactMap(\.kind.name).filter { seen.insert($0).inserted }
            return names.isEmpty ? nil : names.joined(separator: " and ")
        }

        /// Whether there is any data at all, as far as looks can tell.
        var hasData: Bool { !body.isEmpty || !pieces.isEmpty || afterColon != nil }

        /// Whether `tool` reads the kind of data there is, rather than any text at all.
        func reads(_ tool: AnyTool) -> Bool { suits(tool) && (Advisor.vocabulary[tool.id]?.takesWords != true || fits[tool.id] != nil) }

        /// Whether `tool` could work on the data there is. Only says no when the data is recognisably something else.
        func suits(_ tool: AnyTool) -> Bool {
            if fits[tool.id] != nil { return true }
            switch tool.id {
            // Shop tills do not read links, and one document has nothing to be compared with.
            case "barcode" where pieces.contains { $0.kind.tools.contains("qr.code") }: return false
            case "text.diff" where !body.isEmpty: return halves != nil || !Advisor.vocabularyHits(request, for: ["text.diff"]).isEmpty
            default: break
            }
            let anyText = Advisor.vocabulary[tool.id]?.takesWords == true || ["text.lines", "text.diff", "regex.test"].contains(tool.id) || tool.kind == .script
            if body.isEmpty {
                // The data is there, and does not look like what this tool reads: "86400 seconds" is no address, and quoted
                // words are neither JSON nor an SSH key. A bare number may be anything, also only "five of them".
                return anyText || tool.io.input == .none || !pieces.contains { $0.kind == Self.quote || $0.kind.pattern != "\\b\\d+\\b" }
            }
            if tool.io.input == .none { return false }        // it makes something from nothing: the data would be ignored
            if anyText { return true }
            if SmartBox.looksLikeBrokenJSON(body) || (bodyDetections.first?.score.confidence ?? 0) >= 0.7 {
                let languages = Set(bodyDetections.prefix(3).filter { $0.score.confidence >= 0.7 }.map(\.tool.io.inputLanguage)).subtracting([.plain])
                // A converter that reads either side ("convert.json-csv") does not declare one language; its id names both.
                let named = tool.id.split { !$0.isLetter }.map(String.init)
                return languages.contains(tool.io.inputLanguage) || languages.contains { named.contains($0.rawValue) }
            }
            return SmartBox.listFacts(body) == nil
        }

        static func == (a: Finder, b: Finder) -> Bool { a.request == b.request && a.body == b.body }

        static func pieces(in s: String) -> [(kind: Look, text: String)] {
            var found: [(range: NSRange, kind: Look, text: String)] = []
            let whole = NSRange(s.startIndex..., in: s)
            func add(_ range: NSRange, _ look: Look) {
                guard range.location != NSNotFound, range.length > 0, !found.contains(where: { NSIntersectionRange($0.range, range).length > 0 }), let r = Range(range, in: s) else { return }
                // The semicolon of "&eacute;" is part of it.
                let text = look == quote ? String(s[r]) : s[r].trimmingCharacters(in: CharacterSet(charactersIn: look.tools == ["html.entities"] ? ",:?!" : ",;:?!"))
                if !text.isEmpty { found.append((range, look, text)) }
            }
            // Whole documents first: the quotes in `{"a": 1}` mark nothing.
            for (look, regex) in regexes.prefix(documentLooks) { for m in regex.matches(in: s, range: whole) { add(m.range, look) } }
            for m in quoted?.matches(in: s, range: whole) ?? [] {
                if let group = (1..<m.numberOfRanges).map({ m.range(at: $0) }).first(where: { $0.location != NSNotFound }) { add(group, quote) }
            }
            // "the word marmalade" marks its data as well as quotes would.
            for m in spoken?.matches(in: s, range: whole) ?? [] { add(m.range(at: 1), quote) }
            for (look, regex) in regexes.dropFirst(documentLooks) { for m in regex.matches(in: s, range: whole) { add(m.range, look) } }
            return found.sorted { $0.range.location < $1.range.location }.map { ($0.kind, $0.text) }
        }

        private var afterColon: String? {
            guard let r = request.range(of: ": ") else { return nil }
            let rest = request[r.upperBound...].trimmingCharacters(in: .whitespaces)
            return rest.isEmpty ? nil : rest
        }

        /// The two sides of a comparison: separated by a blank line, a rule or "vs", or simply two lines.
        private var halves: (String, String)? {
            for separator in ["\n---\n", "\n===\n", "\nvs\n", "\nversus\n", "\n\n"] {
                let parts = body.components(separatedBy: separator).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                if parts.count == 2 { return (parts[0], parts[1]) }
            }
            let lines = body.split(whereSeparator: \.isLineBreak).map(String.init)
            return lines.count == 2 ? (lines[0], lines[1]) : nil
        }

        /// What `tool` would run on; nil when nothing in the text looks like it.
        func material(for tool: AnyTool) -> Material? {
            guard tool.io.input == .text else { return nil }
            func texts(_ id: String, in list: [(kind: Look, text: String)]) -> [String] { list.filter { $0.kind.tools.contains(id) }.map(\.text) }
            let everywhere = body.isEmpty ? pieces : pieces + Self.pieces(in: String(body.prefix(4000)))
            switch tool.id {
            case "cidr.calc":
                let found = texts(tool.id, in: everywhere)
                guard let block = found.first(where: { $0.contains("/") }) else { return found.first.map { Material(input: $0) } ?? own }
                // "is A inside B": the tool reads that as "A in B".
                if let address = found.first(where: { !$0.contains("/") }) { return Material(input: "\(address) in \(block)") }
                return Material(input: block)
            case "semver.compare":
                let found = texts(tool.id, in: everywhere)
                return found.isEmpty ? own : Material(input: found.joined(separator: "\n"))
            case "text.diff":
                if let halves { return Material(input: halves.0, second: halves.1) }
                let quotes = pieces.filter { $0.kind == Self.quote }.map(\.text)
                if quotes.count == 2 { return Material(input: quotes[0], second: quotes[1]) }
                if pieces.count == 2, body.isEmpty, pieces[0].kind == pieces[1].kind { return Material(input: pieces[0].text, second: pieces[1].text) }
                return body.isEmpty ? nil : Material(input: body)
            case "http.reference", "mime.lookup":
                return texts(tool.id, in: everywhere).first.map { Material(input: $0) } ?? own
            default:
                if !body.isEmpty { return Material(input: body) }
                return own ?? texts(tool.id, in: pieces).first.map { Material(input: $0) }
            }
        }

        /// Data that is marked as such, whatever tool it is for.
        private var own: Material? {
            if !body.isEmpty { return Material(input: body) }
            let quotes = pieces.filter { $0.kind == Self.quote }
            if quotes.count == 1 { return Material(input: quotes[0].text) }
            return afterColon.map { Material(input: $0) }
        }
    }
}

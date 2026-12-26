import Foundation
import UniformTypeIdentifiers

/// Requests that need no document: make something ("give me 2 uuids", "password without symbols", "every 5 minutes cron"),
/// or answer something about one value ("255 in hex", "what time is it in tokyo", "how many ips in 10.0.0.0/22").
/// Each family reads the whole sentence with its own word list; a word it does not know ends it.
extension SmartBox {

    public struct Command: Sendable {
        /// Bucket for learning ("id", "random", "time").
        public let name: String
        public let actions: [Action]
        /// The person said exactly what they want ("uuid v7"), so habits must not reorder the answer.
        public var isExact = false

        public static func parse(_ text: String, tools: [String: AnyTool]) -> Command? {
            Sentence(text).flatMap { parse($0, tools: tools) }
        }

        static func parse(_ typed: Sentence, tools: [String: AnyTool]) -> Command? {
            guard !typed.truncated else { return nil }
            // A value may be on the line below the question; anything longer is a document, not a value.
            guard let s = typed.body == nil ? typed : typed.joined, s.words.count <= 24 else { return nil }
            let kit = Kit(sentence: s, tools: tools)
            for word in s.words {
                if let make = makers[word.text], let made = make(kit) { return made }
            }
            // In two steps: one chain of nine is more than the compiler's type checker likes.
            if let made = kit.time() ?? kit.schedule() ?? kit.measure() ?? kit.numberBase() ?? kit.shade() ?? kit.colour() { return made }
            return kit.reference() ?? kit.network() ?? kit.versions() ?? kit.numbers()
        }

        /// The noun that names the thing to make → the rule that reads the rest.
        private static let makers: [String: @Sendable (Kit) -> Command?] = {
            var out: [String: @Sendable (Kit) -> Command?] = [:]
            func on(_ words: String, _ rule: @escaping @Sendable (Kit) -> Command?) { for w in words.split(separator: " ") { out[String(w)] = rule } }
            on("uuid uuid1 uuid4 uuid7 ulid nanoid objectid identifier id") { $0.identifiers() }
            on("password passphrase pin hex token secret bytes byte string strings code codes alphanumeric") { $0.randomText() }
            on("key keys keypair") { $0.keys() ?? $0.randomText() }
            on("lorem placeholder dummy filler") { $0.placeholderText() ?? $0.placeholderImage() ?? $0.people() }
            on("fake mock test sample example random") { $0.people() ?? $0.placeholderText() ?? $0.randomText() }
            on("pkce verifier challenge") { $0.pkce() }
            on("gitignore") { $0.gitignore() }
            return out
        }()

        // MARK: Units

        enum Family: Sendable { case bytes, css, duration, rate }
        struct Unit: Sendable {
            let family: Family
            /// As the converter tools read it.
            let symbol: String
            let factor: Double
            /// In a sentence, after a number.
            let name: String
        }
        static func unit(_ word: String) -> Unit? { units[word] }
        private static let units: [String: Unit] = {
            var out: [String: Unit] = [:]
            func add(_ f: Family, _ symbol: String, _ factor: Double, _ name: String, _ words: String) {
                for w in words.split(separator: " ") { out[String(w)] = Unit(family: f, symbol: symbol, factor: factor, name: name) }
            }
            add(.bytes, "bytes", 1, "bytes", "byte bytes"); add(.bytes, "bits", 0.125, "bits", "bit bits")
            for (i, (p, long, binary)) in [("K", "kilo", "kibi"), ("M", "mega", "mebi"), ("G", "giga", "gibi"), ("T", "tera", "tebi"), ("P", "peta", "pebi")].enumerated() {
                let l = p.lowercased()
                add(.bytes, p + "B", pow(1000, Double(i + 1)), p + "B", "\(l)b \(long)byte \(long)bytes")
                add(.bytes, p + "iB", pow(1024, Double(i + 1)), p + "iB", "\(l)ib \(binary)byte \(binary)bytes")
            }
            add(.css, "px", 1, "px", "px pixel pixels"); add(.css, "rem", 16, "rem", "rem rems"); add(.css, "em", 16, "em", "em ems"); add(.css, "pt", 4.0 / 3, "pt", "pt point points")
            add(.duration, "ns", 1e-9, "nanoseconds", "ns nanosecond nanoseconds"); add(.duration, "us", 1e-6, "microseconds", "us µs microsecond microseconds")
            add(.duration, "ms", 1e-3, "milliseconds", "ms msec millisecond milliseconds millis"); add(.duration, "s", 1, "seconds", "s sec secs second seconds")
            add(.duration, "min", 60, "minutes", "min mins minute minutes"); add(.duration, "h", 3600, "hours", "h hr hrs hour hours")
            add(.duration, "d", 86400, "days", "day days"); add(.duration, "w", 604_800, "weeks", "week weeks wk wks"); add(.duration, "y", 31_557_600, "years", "year years yr yrs")
            for (word, bits) in [("bps", 1.0), ("kbps", 1e3), ("mbps", 1e6), ("gbps", 1e9)] { add(.rate, word, bits, word == "bps" ? word : word.prefix(1).uppercased() + "bps", word) }
            for (word, bits) in [("kb/s", 8e3), ("mb/s", 8e6), ("gb/s", 8e9), ("kib/s", 8192), ("mib/s", 8_388_608), ("gib/s", 8_589_934_592)] {
                add(.rate, word, bits, word.prefix(1).uppercased() + word.dropFirst().replacingOccurrences(of: "b/s", with: "B/s"), word)
            }
            return out
        }()
    }

    // MARK: - The rules

    /// One sentence and the tools, with what every rule needs.
    struct Kit: Sendable {
        let sentence: Sentence
        let tools: [String: AnyTool]
        var words: [Word] { sentence.words }

        /// Tools that take text but make something need an input that is not empty (an empty one never runs) and that
        /// they do not mistake for data. The typed request would be read as a PKCE verifier, or as an id to decode.
        static let nothing = "\n"

        func action(_ id: String, _ options: OptionValues, input: String?, title: String, detail: String? = nil, headline: String, reason: String, confidence: Double = 0.95) -> Action? {
            SmartBox.requested(tools[id], options, input: input, title: title, detail: detail, headline: headline, reason: reason, confidence: confidence)
        }
        func command(_ name: String, _ actions: Action?..., exact: Bool = false) -> Command? {
            guard let first = actions.first, let lead = first else { return nil }
            return Command(name: name, actions: [lead] + actions.dropFirst().compactMap { $0 }, isExact: exact)
        }

        /// Reads every word with one list, handing numbers and meanings to `take` in order. False as soon as a word is
        /// not in the list, or `take` refuses it.
        func readAll<M>(_ list: Lexicon<M>, number: (Int) -> Bool = { _ in false }, take: (M) -> Bool) -> Bool {
            var i = 0
            while i < words.count {
                if let m = list.match(words, at: i) {
                    guard take(m.meaning) else { return false }
                    i += m.length
                } else if let n = words[i].number, !words[i].isData {
                    guard number(n) else { return false }
                    i += 1
                } else { return false }
            }
            return true
        }

        // MARK: Identifiers

        private enum ID: Sendable { case noise, kind(String), version(String), wantsVersion, upper, lower, noHyphens, braces, length, wantsLength }
        private static let idWords = Lexicon<ID>([
            ("a|an|some|new|random|unique|fresh|more|another|of|the|with|in|value|please|and|me|generate|generated|generator|only", .noise),
            ("give|make|get|show|create|generate|produce|print|build|roll|output|write me|us?", .noise),
            ("uuid", .kind("uuid4")), ("uuid4", .version("uuid4")), ("uuid7", .version("uuid7")), ("uuid1", .version("uuid1")), ("ulid", .kind("ulid")), ("nanoid", .kind("nanoid")), ("objectid", .kind("objectid")),
            ("unique|random identifier|id", .kind("uuid4")), ("identifier", .kind("uuid4")),
            ("v4|v.4", .version("uuid4")), ("v7", .version("uuid7")), ("v1", .version("uuid1")), ("version|ver|v|type", .wantsVersion),
            ("sortable|time-ordered|time-sortable|time-based|ordered|chronological", .version("uuid7")), ("time ordered|sortable|sorted|based", .version("uuid7")),
            ("in? uppercase|upper|capitals|caps", .upper), ("capital letters", .upper), ("uppercase letters", .upper), ("in? lowercase", .lower),
            ("without|no|minus|remove|strip the? any? dash|hyphen", .noHyphens), ("with no dash|hyphen", .noHyphens), ("unhyphenated|undashed|dashless", .noHyphens), ("without hyphens|dashes", .noHyphens),
            ("with|in curly? brace|brackets", .braces), ("character|char|letter|letters long?", .length), ("of? length|size of?", .wantsLength), ("long", .noise),
        ])

        func identifiers() -> Command? {
            var kind: String?, version: String?, count: Int?, length: Int?
            var options: OptionValues = [:]
            var wantsVersion = false, wantsLength = false, seenNoun = false
            var pending: Int?
            let ok = readAll(Self.idWords, number: { n in
                if wantsVersion { wantsVersion = false; version = "uuid\(n)"; return [1, 4, 7].contains(n) }
                if wantsLength { wantsLength = false; length = n; return true }
                // "uuid 7" is a version, "7 uuids" a count.
                if seenNoun, kind == "uuid4", version == nil, [1, 4, 7].contains(n) { version = "uuid\(n)"; return true }
                guard pending == nil else { return false }
                pending = n
                return true
            }, take: { m in
                switch m {
                case .noise: break
                case .kind(let k):
                    guard kind == nil || kind == k else { return false }
                    kind = k; seenNoun = true
                    if let n = pending { count = n; pending = nil }
                case .version(let v): version = v; if v.hasPrefix("uuid"), kind == nil { kind = "uuid4"; seenNoun = true; if let n = pending { count = n; pending = nil } }
                case .wantsVersion: wantsVersion = true
                case .upper: options["uppercase"] = .bool(true)
                case .lower: options["uppercase"] = .bool(false)
                case .noHyphens: options["hyphens"] = .bool(false)
                case .braces: options["braces"] = .bool(true)
                case .length: guard let n = pending else { return false }; length = n; pending = nil
                case .wantsLength: wantsLength = true
                }
                return true
            })
            guard ok, let kind, !wantsVersion, !wantsLength else { return nil }
            if words.count == 1, ["identifier", "id"].contains(words[0].text) { return nil }
            // "time ordered" by itself says nothing about ids; the noun has to be there.
            guard words.contains(where: { ["uuid", "uuid1", "uuid4", "uuid7", "ulid", "nanoid", "objectid", "identifier", "id"].contains($0.text) }) else { return nil }
            count = count ?? pending
            // More than the tool makes at once: it says so beside what it made.
            let n = max(count ?? 1, 1)
            let isUUID = kind == "uuid4"
            guard isUUID || version == nil else { return nil }
            if let length { guard kind == "nanoid", (2...128).contains(length) else { return nil }; options["nanoLength"] = .int(length) }
            if !isUUID, options["hyphens"] != nil || options["braces"] != nil { return nil }
            // Only UUIDs have a setting for this. For the others it is a step of its own (`finished`).
            if !isUUID, options["uppercase"] != nil { return nil }
            let chosen = isUUID ? version ?? "uuid4" : kind

            func make(_ k: String, instead: Bool) -> Action? {
                var o = options
                o["mode"] = .string("generate"); o["kind"] = .string(k); o["count"] = .int(n)
                let name = k.hasPrefix("uuid") ? "UUID v\(k.dropFirst(4))" : k == "ulid" ? "ULID" : k == "nanoid" ? "Nano ID" : "ObjectId"
                let noun = (k.hasPrefix("uuid") ? "UUID" : name) + (n == 1 ? "" : "s")
                var headline = n == 1 ? noun : "\(Reckoning.grouped("\(min(n, SmartBox.mostIDs))")) \(noun)"
                if k.hasPrefix("uuid") { headline += ", version \(k.dropFirst(4))" }
                if o["uppercase"] == .bool(true) { headline += ", in uppercase" }
                if let length { headline += ", \(length) characters" }
                if o["hyphens"] == .bool(false) { headline += ", no hyphens" }
                return action("id.generate", o, input: Self.nothing, title: instead ? "\(name) instead" : n == 1 ? name : "\(n) × \(name)", headline: headline,
                              reason: instead ? "Another kind" : "Generate \(n == 1 ? "an identifier" : "\(n) identifiers")", confidence: instead ? 0.9 : 0.95)
            }
            if length != nil { return command("id", make(chosen, instead: false), exact: true) }
            let other = chosen == "uuid7" ? "uuid4" : "uuid7"
            return command("id", make(chosen, instead: false), make(other, instead: true), exact: version != nil || !isUUID)
        }

        // MARK: Passwords and random strings

        private enum Secret: Sendable { case noise, kind(String), shape(String), length, words, bytes, bits, wantsLength, no(String), yes(String), bare(String), or, only(String) }
        private static let secretWords = Lexicon<Secret>([
            ("a|an|some|new|random|secure|strong|good|safe|unique|fresh|another|of|with|that|made|please|me|value|cryptographically|very|really|generated|generator|containing|the", .noise),
            ("give|make|get|show|create|generate|produce|print|build|roll|output|write me|us?", .noise), ("at least", .noise), ("that|which is|are", .noise), ("long", .noise), ("in|as hex", .shape("hex")), ("in|as base64", .shape("base64")),
            ("easy to remember|type", .kind("passphrase")), ("i|we can|could actually|easily|really? remember|memorise|memorize", .kind("passphrase")), ("memorable password?", .kind("passphrase")), ("diceware", .kind("passphrase")),
            ("password", .kind("password")), ("passphrase", .kind("passphrase")), ("pin code|number?", .kind("pin")), ("number code", .kind("pin")), ("code", .kind("pin")), ("hex string|key|token|secret|value|bytes|number?", .kind("hex")),
            ("token", .kind("token")), ("secret key?", .kind("token")), ("api|session|signing|jwt key|token|secret", .kind("token")), ("key", .kind("token")),
            ("base64 string|key|token|secret?", .kind("base64")), ("urlsafe base64? string|key|token|secret?", .kind("base64url")), ("base64url string|key|token?", .kind("base64url")),
            ("random string", .kind("alnum")), ("string", .kind("string")), ("alphanumeric string|code|password?", .kind("alnum")), ("random bytes|byte", .kind("bytes")),
            ("character|char|characters|chars|letter|letters", .length), ("digit|digits", .length), ("word|words", .words), ("byte|bytes", .bytes), ("bit|bits", .bits), ("length|size of?", .wantsLength), ("of length|size", .wantsLength),
            ("without|no|excluding|minus special|symbol characters|character|char|chars", .no("symbols")), ("with no special characters|character", .no("symbols")), ("without|no|excluding|minus any? symbol|punctuation|specials", .no("symbols")), ("with no symbol|punctuation", .no("symbols")),
            ("without|no|excluding|minus any? digit|digits|number|numbers", .no("digits")), ("with no digit|digits|number|numbers", .no("digits")), ("without|no any? uppercase|capitals|capital letters?", .no("upper")), ("without|no any? lowercase letters?", .no("lower")),
            ("with|including symbol|punctuation", .yes("symbols")), ("with|including special character|characters", .yes("symbols")), ("with|including number|numbers|digit|digits", .yes("digits")), ("with|including capitals|uppercase letters?", .yes("upper")),
            ("or|nor|and", .or), ("symbol|punctuation", .bare("symbols")), ("number|numbers|digits", .bare("digits")), ("uppercase|capitals", .bare("upper")), ("without|no ambiguous|confusing|similar|lookalike characters|character|letters", .no("ambiguous")),
            ("letters and number|digits|digit only?", .only("alnum")), ("only letters", .only("letters")), ("letters only", .only("letters")), ("only letters and number|digit", .only("alnum")), ("lowercase only", .only("lower")), ("only lowercase letters?", .only("lower")),
        ])

        func randomText() -> Command? {
            // A label in a form, not a request.
            if words.count == 1, ["secret", "string"].contains(words[0].text) { return nil }
            // "255 hex" is about the number, not 255 of something.
            if words.count == 2, words[0].number != nil, words[1].text == "hex" { return nil }
            var kind: String?, length: Int?, bytes: Int?, wordCount: Int?, count: Int?, pending: Int?
            var options: OptionValues = [:]
            var wantsLength = false, negative = false, shape: String?, nounAt = -1, position = 0
            let ok = readAll(Self.secretWords, number: { n in
                position += 1
                if wantsLength { length = n; wantsLength = false; return true }
                if let p = pending { guard count == nil else { return false }; count = p }
                pending = n
                return true
            }, take: { m in
                position += 1
                defer { switch m { case .no, .or, .bare: break; default: negative = false } }
                switch m {
                case .noise, .or: break
                case .shape(let k): shape = k
                case .kind(let k):
                    // "6 digit pin": the digits are its length, not a second thing to make.
                    let general: Set<String> = ["token", "string", "bytes"]
                    if kind == nil || general.contains(kind ?? "") || (kind == "password" && k == "passphrase") { kind = k }
                    else if !general.contains(k), k != kind, !(kind == "passphrase" && k == "password") { return false }
                    nounAt = position
                    if let n = pending { if k == "bytes" { bytes = n } else { count = n }; pending = nil }
                case .length: guard let n = pending else { return kind != nil }; length = n; pending = nil
                case .words: guard let n = pending else { return false }; wordCount = n; pending = nil
                case .bytes: guard let n = pending else { return false }; bytes = n; pending = nil; if kind == nil { kind = "bytes" }
                case .bits: guard let n = pending, n % 8 == 0 else { return false }; bytes = n / 8; pending = nil
                case .wantsLength: wantsLength = true
                case .no("ambiguous"): options["excludeAmbiguous"] = .bool(true)
                // "without numbers or symbols"
                case .no(let set): options[set] = .bool(false); negative = true
                case .bare(let set): options[set] = .bool(!negative)
                case .yes(let set): options[set] = .bool(true)
                case .only("alnum"): options["symbols"] = .bool(false)
                case .only("lower"): for k in ["symbols", "digits", "upper"] { options[k] = .bool(false) }
                case .only: options["symbols"] = .bool(false); options["digits"] = .bool(false)
                }
                return true
            })
            guard ok, !wantsLength, var kind, nounAt > 0 || bytes != nil else { return nil }
            // "a 4 digit code" is a PIN; "code" by itself is anything.
            if kind == "pin", length == nil, words.contains(where: { $0.text == "code" }), !words.contains(where: { $0.text == "pin" || $0.text == "number" }) { return nil }
            // "test" and "string" are everyday words: a random string has to be asked for as one.
            let saysRandom = words.contains { ["random", "alphanumeric"].contains($0.text) }
            if kind == "string" { guard saysRandom || length != nil else { return nil }; kind = "alnum" }
            // "1024 bytes" is a size; "32 random bytes" and "give me 32 bytes in hex" are requests.
            if kind == "bytes" { guard saysRandom || shape != nil && Self.asks.match(words, at: 0) != nil else { return nil }; kind = "hex" }
            if let shape { guard ["hex", "token"].contains(kind) else { return nil }; kind = shape }
            if words.count == 1, ["key", "bytes", "byte", "string", "code", "random"].contains(words[0].text) { return nil }
            if kind == "token", words.contains(where: { $0.text == "key" }), !saysRandom, bytes == nil, length == nil,
               !words.contains(where: { ["secret", "api", "session", "signing", "jwt", "secure"].contains($0.text) }) { return nil }
            // "password 32": a number after the noun is its size.
            if let n = pending {
                // "hex of 255" is about the number.
                if words.count > 1, words[words.count - 2].text == "of" { return nil }
                switch kind {
                case "passphrase": wordCount = wordCount ?? n
                case "hex", "token", "base64", "base64url": bytes = bytes ?? n
                default: length = length ?? n
                }
            }
            if wordCount != nil, kind == "password" { kind = "passphrase" }
            let n = max(count ?? 1, 1)
            var said: String
            var noun: String
            switch kind {
            case "passphrase":
                options = [:]
                if let w = wordCount { options["words"] = .int(min(max(w, 2), 20)) }
                said = wordCount.map { ", \(min(max($0, 2), 20)) words" } ?? ""
                noun = "Passphrase"
            case "pin":
                guard bytes == nil, wordCount == nil else { return nil }
                options = ["length": .int(min(max(length ?? 6, 1), 1024))]
                said = ", \(min(max(length ?? 6, 1), 1024)) digits"
                noun = "PIN"
            case "hex", "token", "base64", "base64url":
                guard wordCount == nil else { return nil }
                // Two characters of hex are one byte; four of Base64 are three.
                if bytes == nil, let length { bytes = kind.hasPrefix("base64") ? length * 3 / 4 : length / 2 }
                let size = min(max(bytes ?? 32, 1), 1024)
                options = ["bytes": .int(size)]
                said = ", \(size) bytes"
                noun = kind == "token" ? "Token" : kind == "hex" ? "Random hex" : "Random Base64"
                if kind == "token" { kind = "hex" }
            case "alnum":
                guard bytes == nil, wordCount == nil else { return nil }
                options = length.map { ["length": .int(min(max($0, 1), 1024))] } ?? [:]
                said = length.map { ", \($0) characters" } ?? ""
                noun = "Random string"
            default:
                guard bytes == nil else { return nil }
                let size = length.map { min(max($0, 4), 1024) }
                if let size { options["length"] = .int(size) }
                said = ", \(size ?? 20) characters"
                noun = "Password"
                if options["upper"] == .bool(false) { said += ", no capitals" }
                if options["lower"] == .bool(false) { said += ", no small letters" }
                if options["symbols"] == .bool(false) { said += ", no symbols" }
                if options["digits"] == .bool(false) { said += ", no digits" }
            }
            options["kind"] = .string(kind); options["count"] = .int(n)
            let plural = noun.hasPrefix("Random") ? "\(n) × \(noun)" : "\(n) \(noun == "PIN" ? "PINs" : noun.lowercased() + "s")"
            let lead = action("random.string", options, input: nil, title: n == 1 ? noun : "\(n) × \(noun)", headline: (n == 1 ? noun : plural) + said, reason: "Random, made on this Mac")
            func instead(_ k: String, _ title: String, _ headline: String, _ why: String) -> Action? {
                var o: OptionValues = ["kind": .string(k), "count": .int(n)]
                if k == "base64" { o["bytes"] = options["bytes"] }
                return action("random.string", o, input: nil, title: title, headline: headline, reason: why, confidence: 0.9)
            }
            switch kind {
            case "password": return command("random", lead, instead("passphrase", "Passphrase instead", n == 1 ? "Passphrase" : "\(n) passphrases", "Easier to type"))
            case "passphrase": return command("random", lead, instead("password", "Password instead", n == 1 ? "Password" : "\(n) passwords", "Shorter"))
            case "hex": return command("random", lead, instead("base64", "Base64 instead", "Random Base64\(said)", "The same bytes, shorter"))
            default: return command("random", lead)
            }
        }

        // MARK: Keys

        private enum Key: Sendable { case noise, noun, kind(String), curve(String), bits, format(String) }
        private static let keyWords = Lexicon<Key>([
            ("a|an|some|new|fresh|random|private|public|and|the|me|with|of|strong|in|as|for|another|format|signing|encryption|elliptic|curve", .noise),
            ("give|make|get|show|create|generate|produce|print|build|output|write me|us?", .noise),
            ("key|keys|keypair pair|pairs?", .noun), ("rsa", .kind("rsa")), ("ed25519|eddsa", .kind("ed25519")), ("ssh", .format("ssh")), ("ec|ecdsa|ecc|es256|p256|p-256|secp256r1|prime256v1", .kind("p256")),
            ("es384|p384|p-384|secp384r1", .kind("p384")), ("es512|p521|p-521|secp521r1", .kind("p521")), ("aes|symmetric", .kind("symmetric")), ("aes-256|aes256", .curve("256")), ("aes-128|aes128", .curve("128")),
            ("rsa2048", .kind("rsa2048")), ("rsa4096", .kind("rsa4096")), ("bit|bits", .bits), ("jwk", .format("jwk")), ("pem", .format("pem")), ("openssh", .format("ssh")),
        ])

        func keys() -> Command? {
            var kind: String?, bits: Int?, format: String?, noun = false
            let ok = readAll(Self.keyWords, number: { n in guard bits == nil else { return false }; bits = n; return true }, take: { m in
                switch m {
                case .noise: break
                case .noun: noun = true
                case .kind(let k): kind = k
                case .curve(let b): kind = "symmetric"; bits = Int(b)
                case .bits: return bits != nil
                case .format(let f): format = f
                }
                return true
            })
            guard ok, noun, kind != nil || format != nil else { return nil }
            var options: OptionValues = [:]
            let name: String
            switch kind ?? "ed25519" {
            case "rsa", "rsa2048", "rsa4096":
                let size = kind == "rsa4096" ? 4096 : bits ?? 2048
                guard [2048, 3072, 4096].contains(size) else { return nil }
                options["kind"] = .string("rsa\(size)"); name = "RSA key pair, \(size) bits"
            case "symmetric":
                let size = bits ?? 256
                guard [128, 192, 256, 512].contains(size) else { return nil }
                options["kind"] = .string("symmetric"); options["symmetricBits"] = .string(String(size)); name = "Symmetric key, \(size) bits"
                format = nil
            case let k: options["kind"] = .string(k); name = (k == "ed25519" ? "Ed25519" : k.uppercased().replacingOccurrences(of: "P", with: "P-")) + " key pair"
            }
            if let format { options["format"] = .string(format) }
            let lead = action("key.generate", options, input: nil, title: name.components(separatedBy: ",")[0], headline: name, reason: "Made on this Mac, never sent anywhere")
            guard kind?.hasPrefix("rsa") == true else { return command("key", lead, exact: true) }
            var other = options; other["kind"] = .string("ed25519")
            return command("key", lead, action("key.generate", other, input: nil, title: "Ed25519 instead", headline: "Ed25519 key pair", reason: "Smaller and faster", confidence: 0.9), exact: true)
        }

        private static let pkceWords = Lexicon<Bool>([
            ("a|an|new|random|the|me|for|oauth|and|with|some|code|s256|values|value|pair|pairs|set|of|generator", false), ("give|make|get|show|create|generate|produce me?", false),
            ("pkce", true), ("code verifier", true), ("verifier", true), ("code challenge", true), ("challenge", false),
        ])
        func pkce() -> Command? {
            var said = false
            if words.count == 1, words[0].text == "verifier" { return nil }
            guard readAll(Self.pkceWords, take: { said = said || $0; return true }), said else { return nil }
            return command("pkce", action("oauth.pkce", [:], input: Self.nothing, title: "PKCE pair", headline: "PKCE verifier and challenge", reason: "A new pair for one sign-in"))
        }

        // MARK: Placeholder text, people, pictures

        private enum Filler: Sendable { case noise, noun, weak, unit(String), flavour(String), format(String) }
        private static let fillerWords = Lexicon<Filler>([
            ("a|an|some|of|the|me|with|worth|random|as|in|more|for|page|please|text|copy", .noise), ("give|make|get|show|create|generate|produce|print|build|output|write me|us?", .noise),
            ("lorem", .noun), ("placeholder|dummy|filler text|copy|content|paragraph|sentence|words", .noun), ("placeholder|dummy|filler", .weak), ("sample|random|test text|copy", .weak),
            ("paragraph", .unit("paragraphs")), ("sentence", .unit("sentences")), ("word|words", .unit("words")),
            ("hipster", .flavour("hipster")), ("tech|techy", .flavour("tech")), ("corporate|business", .flavour("corporate")), ("cupcake", .flavour("cupcake")), ("html", .format("html")), ("markdown", .format("markdown")),
        ])
        func placeholderText() -> Command? {
            var noun = false, weak = false, unit: String?, count: Int?
            var options: OptionValues = [:]
            let ok = readAll(Self.fillerWords, number: { n in guard count == nil else { return false }; count = n; return true }, take: { m in
                switch m {
                case .noise: break
                case .noun: noun = true
                case .weak: weak = true
                case .unit(let u): unit = u
                case .flavour(let f): options["flavour"] = .string(f)
                case .format(let f): options["format"] = .string(f)
                }
                return true
            })
            // "dummy text" is a request; "sample text" only when a number or "give me" says so.
            if ok, !noun, weak { noun = (count != nil && unit != nil) || sentence.isPolite || Self.asks.match(words, at: 0) != nil }
            guard ok, noun else { return nil }
            // "placeholder paragraph": the noun carried the unit.
            let u = unit ?? (words.contains { $0.text == "sentence" } ? "sentences" : words.contains { $0.text == "words" } ? "words" : "paragraphs")
            let n = min(max(count ?? 1, 1), 500)
            options["unit"] = .string(u); options["count"] = .int(n)
            let size = "\(n) \(n == 1 ? String(u.dropLast()) : u)"
            return command("lorem", action("lorem.ipsum", options, input: nil, title: "Lorem ipsum", detail: size, headline: "Placeholder text, \(size)", reason: "Placeholder text"))
        }
        static let asks = Lexicon<Bool>([("give|make|get|show|create|generate|produce|print|build|output|write me|us?", true)])

        private enum Picture: Sendable { case noise, placeholder, image, by, format(String), colour }
        private static let pictureWords = Lexicon<Picture>([
            ("a|an|of|the|me|with|size|sized|at|please|new|some", .noise), ("give|make|get|show|create|generate|produce|build me|us?", .noise), ("placeholder|dummy", .placeholder), ("image|picture|img|photo|graphic|banner|thumbnail", .image),
            ("by|x", .by), ("as? svg", .format("svg")), ("as? png", .format("png")), ("as? jpg|jpeg", .format("jpeg")), ("in", .colour), ("pixels|px|wide|high", .noise),
        ])
        func placeholderImage() -> Command? {
            var sizes: [Int] = [], options: OptionValues = [:], sure = false, i = 0
            while i < words.count {
                if let m = Self.pictureWords.match(words, at: i) {
                    i += m.length
                    switch m.meaning {
                    case .placeholder: sure = true
                    case .format(let f): options["format"] = .string(f)
                    case .colour:
                        // "in blue", "in #3D7BFF"
                        guard i < words.count, Kit.isColour(sentence.typed(i), tools: tools) else { return nil }
                        options["background"] = .string(sentence.typed(i)); i += 1
                    default: break
                    }
                } else if let n = words[i].number { sizes.append(n); i += 1 } else {
                    let parts = words[i].text.split(whereSeparator: { $0 == "x" || $0 == "×" }).compactMap { Int($0) }
                    guard parts.count == 2, words[i].text.filter({ $0.isLetter || $0 == "×" }).count == 1 else { return nil }
                    sizes += parts; i += 1
                }
            }
            guard sure, sizes.count == 2 || sizes.isEmpty, sizes.allSatisfy({ (1...16_384).contains($0) }) else { return nil }
            if sizes.isEmpty { guard words.contains(where: { Self.pictureWords.contains($0.text) && ["image", "picture", "img", "photo", "banner", "thumbnail"].contains($0.text) }) else { return nil }; sizes = [600, 400] }
            return command("image", action("image.placeholder", options, input: "\(sizes[0])x\(sizes[1])", title: "Placeholder image", headline: "Placeholder image, \(sizes[0]) × \(sizes[1])", reason: "Drawn on this Mac"))
        }

        private enum Person: Sendable { case noise, fake, weak, whole, field(String), format(String), locale(String) }
        private static let personWords = Lexicon<Person>([
            ("a|an|some|of|the|me|with|and|as|in|for|please|random|valid|realistic|more|their|format|file|array|data|list", .noise), ("give|make|get|show|create|generate|produce|print|build|output|write me|us?", .noise),
            ("fake|mock|dummy|fictional|made-up", .fake), ("test|sample|example|random", .weak),
            ("user|person|customer|record|row|contact|employee|employees|contacts|profile|profiles|account|accounts|entity", .whole), ("test|sample|mock|fake data", .whole),
            ("email address?", .field("email")), ("name|names", .field("fullName")), ("full name", .field("fullName")), ("first name", .field("firstName")), ("last name", .field("lastName")), ("username", .field("username")),
            ("phone number?", .field("phone")), ("street address?", .field("street")), ("address", .field("street")), ("postal address", .field("street")), ("city", .field("city")), ("country", .field("country")), ("postcode|zip code?", .field("postcode")), ("company name?", .field("company")),
            ("job title?", .field("jobTitle")), ("iban", .field("iban")), ("credit card number|numbers?", .field("creditCard")), ("card number", .field("creditCard")), ("ip address?", .field("ipv4")), ("ipv4 address?", .field("ipv4")), ("ipv6 address?", .field("ipv6")),
            ("mac address", .field("macAddress")), ("url|links", .field("url")), ("useragent", .field("userAgent")), ("birthday|birthdays|birthdate", .field("birthdate")), ("date", .field("date")), ("price", .field("price")), ("colour", .field("colorHex")), ("age|ages", .field("age")),
            ("json", .format("json")), ("csv", .format("csv")), ("sql inserts|insert|statements?", .format("sql")), ("ndjson|jsonl", .format("ndjson")),
            ("german", .locale("de")), ("french", .locale("fr")), ("spanish", .locale("es")), ("japanese", .locale("jp")), ("english|british|american", .locale("en")),
        ])
        func people() -> Command? {
            var fake = false, weak = false, whole = false, fields: [String] = [], count: Int?, format: String?, locale: String?
            // "random" is noise in the list so that it can sit anywhere, and still counts as asking for made-up data.
            let ok = readAll(Self.personWords, number: { n in guard count == nil else { return false }; count = n; return true }, take: { m in
                switch m {
                case .noise: break
                case .fake: fake = true
                case .weak: weak = true
                case .whole: whole = true
                case .field(let f): if !fields.contains(f) { fields.append(f) }
                case .format(let f): format = f
                case .locale(let l): locale = l
                }
                return true
            })
            // "some sample json", "give me example csv"
            if ok, !whole, fields.isEmpty, format != nil, fake || weak, count != nil || sentence.isPolite || Self.asks.match(words, at: 0) != nil || words[0].text == "some" { whole = true; weak = true }
            guard ok, whole || !fields.isEmpty else { return nil }
            // "test email" can be anything; "give me a test email", "5 test emails" and "test emails as csv" are requests.
            let wanted = count != nil || format != nil || sentence.isPolite || Self.asks.match(words, at: 0) != nil || words[0].text == "some"
            guard fake || (weak || words.contains { $0.text == "random" }) && (wanted || fields == ["creditCard"]) || whole && words.contains(where: { $0.text == "data" }) else { return nil }
            let many = words.contains { source($0).lowercased().hasSuffix("s") && !source($0).lowercased().hasSuffix("ss") && Self.personWords.contains($0.text) }
            let n = min(max(count ?? (whole && fields.isEmpty ? (many || words.contains { $0.text == "data" } ? 10 : 1) : many ? 5 : 1), 1), 10_000)
            // One column is a plain list: nobody who wants a card number wants "creditCard" copied along with it.
            let shape = format ?? (fields.count == 1 && !whole ? "list" : "json")
            // Seed 0: new people each time, as "give me" suggests. The tool's own default repeats itself.
            var options: OptionValues = ["count": .int(n), "format": .string(shape), "seed": .int(0)]
            if !fields.isEmpty { options["fields"] = .string(fields.joined(separator: ", ")) }
            if let locale { options["locale"] = .string(locale) }
            let names = ["fullName": "name", "firstName": "first name", "lastName": "last name", "creditCard": "test card number", "ipv4": "IP address", "ipv6": "IPv6 address", "macAddress": "MAC address", "iban": "IBAN", "url": "URL", "street": "address",
                         "phone": "phone number", "jobTitle": "job title", "userAgent": "user agent", "colorHex": "colour", "birthdate": "birth date"]
            let one = whole || fields.count > 1 ? "fake record" : (fields[0] == "creditCard" ? "" : "fake ") + (names[fields[0]] ?? fields[0])
            let plural = one.hasSuffix("ss") ? one + "es" : one.hasSuffix("y") ? one.dropLast() + "ies" : one + "s"
            let headline = n == 1 ? one.prefix(1).uppercased() + one.dropFirst() : "\(n) \(plural)"
            return command("fake", action("fake.data", options, input: nil, title: "Fake data", detail: shape == "list" ? nil : shape.uppercased(), headline: headline + (format == nil ? "" : " as \(shape.uppercased())"), reason: "Made up on this Mac"))
        }
        private func source(_ w: Word) -> Substring { sentence.source[w.core] }

        // MARK: .gitignore

        private static let ignorable: Set<String> = Set("""
            macos mac osx windows win linux node npm javascript typescript react nextjs next vite vue nuxt svelte sveltekit angular python venv virtualenv poetry uv jupyter ipynb django swift ios xcode swiftpm spm cocoapods pods
            carthage fastlane go rust cargo java maven gradle kotlin android flutter dart csharp dotnet .net unity php laravel composer ruby rails elixir phoenix c cpp c++ cmake terraform tf docker env secrets vscode code
            jetbrains intellij idea pycharm webstorm goland clion rider vim emacs sublime zed cursor claude logs archives sqlite database latex tex hugo jekyll godot firebase serverless aws sam pulumi
            """.split(whereSeparator: \.isWhitespace).map(String.init))
        private static let ignoreWords = Lexicon<Bool>([
            ("a|an|the|me|for|my|and|with|using|plus|project|projects|app|apps|repo|new|on|in|template|package|web", false), ("give|make|get|show|create|generate|produce|build|write me|us?", false), ("gitignore file|template?", true),
        ])
        func gitignore() -> Command? {
            var names: [String] = [], said = false, i = 0
            while i < words.count {
                if let m = Self.ignoreWords.match(words, at: i) { said = said || m.meaning; i += m.length; continue }
                guard !words[i].isData, Self.ignorable.contains(words[i].text) || words[i].text == "node.js" else { return nil }
                names.append(words[i].text == "node.js" ? "node" : words[i].text); i += 1
            }
            guard said, !names.isEmpty else { return nil }
            let list = names.count == 1 ? names[0] : names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
            return command("gitignore", action("gitignore.build", [:], input: names.joined(separator: ", "), title: ".gitignore", headline: ".gitignore for \(list)", reason: "From built-in templates"))
        }
    }

    /// An action for something the person asked for. Free text among the options (a passphrase, a pattern) stays out of the
    /// key, which is stored for learning; a mark that means nothing after a restart tells two of them apart.
    static func requested(_ tool: AnyTool?, _ options: OptionValues, input: String?, title: String, detail: String? = nil, headline: String?, reason: String,
                          confidence: Double = 0.95, opens: Bool = false, second: String? = nil) -> Action? {
        guard let tool else { return nil }
        let unsaid: Set<String> = ["passphrase", "key", "pattern", "nameValue", "secret", "rawKey", "replacement", "label"]
        let hidden = options.filter { unsaid.contains($0.key) }
        var k = key(tool.id, options.filter { !unsaid.contains($0.key) })
        if !hidden.isEmpty { k += (k.contains("|") ? "&" : "|") + "~=\(hidden.map { "\($0.key)\($0.value.stringValue)" }.sorted().hashValue & 0xFFFFFF)" }
        return Action(key: k, tool: tool, options: options, then: nil, inputOverride: input, opensTool: opens, title: title, detail: detail,
                      reason: reason, confidence: confidence, learned: 0, headline: headline, secondaryInput: second)
    }
}

// MARK: - Questions about one value

extension SmartBox.Kit {
    typealias Command = SmartBox.Command
    typealias Lexicon = SmartBox.Lexicon
    typealias Moment = SmartBox.Moment

    // MARK: Time

    private enum Time: Sendable { case noise, time, date, stamp, unix, until(Calendar.Component?), since(Calendar.Component?), between(Calendar.Component?) }
    private static let timeWords = Lexicon<Time>([
        ("what|is|are|the|a|an|of|at|in|to|as|on|it|when|was|will|be|did|for|from|into|convert|turn|change|translate|show|tell|give|get|make|me|current|currently|local|exact|right|here|this|that|please|and|mean|does|value|equal|there|over|exactly", .noise),
        ("time|clock|datetime|timezone|hour", .time), ("time is it", .time), ("time zone", .time), ("date|day|weekday", .date), ("day of the week", .date), ("week number?", .date), ("day number", .date), ("current|this week", .date),
        ("human? readable|human-readable date|time|format?", .date), ("human time|date|format?", .date), ("iso 8601?", .date), ("iso8601|rfc3339|iso-8601", .date), ("normal|actual|real date|time", .date),
        ("timestamp", .stamp), ("unix|epoch|posix time|timestamp|date|seconds|stamp?", .unix), ("unix epoch time|timestamp?", .unix), ("seconds since epoch", .unix), ("milliseconds", .noise),
        ("how long is? it? until|till|to|before", .until(nil)), ("how long is? there? left? until|till|to|before", .until(nil)), ("how much time is? there? left? until|till|to|before", .until(nil)), ("time|countdown left? until|till|to", .until(nil)), ("until|till", .until(nil)),
        ("how? many? days are|is? there|it? left? until|till|to|before", .until(.day)), ("how? many? weeks are|is? there|it? left? until|till|to|before", .until(.weekOfYear)), ("how? many? hours are|is? there|it? left? until|till|to|before", .until(.hour)),
        ("how? many? months are|is? there|it? left? until|till|to|before", .until(.month)), ("how? many? minutes are|is? there|it? left? until|till|to|before", .until(.minute)),
        ("how long ago was|is", .since(nil)), ("how long has? it? been? since", .since(nil)), ("how? many? days have|has? it? passed|been? since", .since(.day)), ("how? many? weeks since", .since(.weekOfYear)), ("how? many? months since", .since(.month)), ("since", .since(nil)),
        ("time|difference|interval|duration between|from", .between(nil)), ("between", .between(nil)), ("difference|duration", .between(nil)), ("how long", .between(nil)), ("how long is|was? it|there? between|from", .between(nil)), ("how much time", .between(nil)),
        ("how? many? business|working|work day|days are|is? there|it? left? until|till|to|before", .until(Moment.workingDay)), ("how? many? weekdays|workdays are|is? there|it? left? until|till|to|before", .until(Moment.workingDay)),
        ("how? many? business|working|work day|days are|is? there? between|from?", .between(Moment.workingDay)), ("how? many? weekdays|workdays are|is? there? between|from?", .between(Moment.workingDay)),
        ("many? seconds", .between(.second)), ("how many? seconds are|is? there? between|from?", .between(.second)), ("many? minutes", .between(.minute)), ("how many? minutes are|is? there? between|from?", .between(.minute)),
        ("many? hours", .between(.hour)), ("how many? hours are|is? there? between|from?", .between(.hour)), ("many? days", .between(.day)), ("how many? days are|is? there? between|from?", .between(.day)),
        ("many? weeks", .between(.weekOfYear)), ("how many? weeks are|is? there? between|from?", .between(.weekOfYear)), ("many? months", .between(.month)), ("how many? months are|is? there? between|from?", .between(.month)),
        ("many? years", .between(.year)), ("how many? years are|is? there? between|from?", .between(.year)),
    ])

    func time() -> Command? {
        // "the time is now", "today is friday": a statement. Asking starts with a question word.
        if let ask = words.first?.text, !["what", "when", "how", "is"].contains(ask), words.contains(where: { ["is", "was", "are"].contains($0.text) && !$0.isData }) { return nil }
        var literal: String?, moments: [Moment] = [], gate = false, unix = false, readable = false, noiseOnly = true
        var until: Calendar.Component??, since: Calendar.Component??, between: Calendar.Component??
        var places: [(zone: String, name: String, said: Bool)] = [], placesEnd = 0
        // "in tokyo and sydney": every place the answer is wanted for.
        var many: [(zone: String, name: String, said: Bool)] = []
        var momentRange: Range<Int>?, typedMoments: [String] = [], asked: Set<String> = []
        var i = 0
        while i < words.count {
            let before = i > 0 ? words[i - 1].text : ""
            let leads = ["in", "at", "for", "to", "from", "into", "the", "over"].contains(before)
            if let m = Moment.match(words, at: i) {
                guard moments.count < 2 else { return nil }
                moments.append(m.moment); typedMoments.append(sentence.typed(i..<(i + m.length))); momentRange = momentRange ?? i..<(i + m.length); i += m.length
                continue
            }
            if let p = SmartBox.Places.match(words, at: i), let last = places.last, sentence.link(i, after: placesEnd) == .joined {
                if many.isEmpty { many = [last]; }
                many.append((p.zone, p.name, true)); places.removeLast(); places.append((p.zone, p.name, true)); i += p.length; placesEnd = i
                continue
            }
            if let p = SmartBox.Places.match(words, at: i),
               leads || SmartBox.Places.isAbbreviation(words[i].text) || before == "time" && words[i].text.utf8.count > 3 || !moments.isEmpty || (i + p.length < words.count && ["time", "timezone", "now"].contains(words[i + p.length].text)) {
                // A place after the list is neither part of it nor where the time is from.
                guard many.isEmpty else { return nil }
                places.append((p.zone, p.name, leads)); i += p.length; placesEnd = i
                continue
            }
            if let m = Self.timeWords.match(words, at: i) {
                switch m.meaning {
                case .noise: break
                case .time: gate = true
                case .date: gate = true; readable = true
                case .stamp: gate = true; if literal == nil { unix = true }
                case .unix: gate = true; unix = true
                case .until(let u): until = .some(u); gate = true
                case .since(let u): since = .some(u); gate = true
                case .between(let u): between = .some(u ?? between ?? nil)
                }
                asked.formUnion(words[i..<(i + m.length)].map(\.text))
                noiseOnly = noiseOnly && words.count > 1
                i += m.length
                continue
            }
            // A Unix timestamp: 9 to 19 digits.
            let typed = sentence.typed(i)
            guard literal == nil, (9...19).contains(typed.utf8.count), typed.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
            literal = typed
            i += 1
        }
        if !many.isEmpty {
            // What is left is where the time was given: "3pm london in tokyo and new york".
            places.removeLast()
            guard places.count <= 1, places.first?.said != true, many.count <= 12, until == nil, since == nil, between == nil, !unix, moments.count <= 1, moments.first.map({ $0.hasClock || $0.isRelative }) ?? true else { return nil }
        }
        guard places.count <= 2 else { return nil }
        func zoned(_ place: (zone: String, name: String, said: Bool)?) -> OptionValues {
            place.map { ["timeZone": .string($0.zone)] } ?? [:]
        }
        /// "what time is it in tokyo", "3pm london in tokyo", "2 hours after 3:45pm": the hour is the answer, and the day is
        /// below it. When the sum ends on another day, or counts in days from a time of day, both are.
        func clockFact(isNow: Bool, hasPlace: Bool) -> String? {
            guard literal == nil else { return nil }
            let saysTime = !asked.isDisjoint(with: ["time", "clock", "hour"])
            if isNow { return saysTime ? "Time" : nil }
            guard let m = moments.first else { return nil }
            // "Tue, 04 Nov 2025 09:30:00 GMT" is a day as much as a time.
            guard !m.offset.isEmpty else { return hasPlace && m.hasClock && (saysTime || m.saysNoDay) || m.isSpoken ? "Time" : nil }
            guard m.countsHours else { return m.hasClock ? nil : saysTime ? "Time" : "Date" }
            var start = m
            start.offset = []
            guard let from = m.isRelative ? Date() : start.date(in: .current), let to = m.date(in: .current) else { return nil }
            return saysTime || m.offset.allSatisfy({ [.hour, .minute, .second].contains($0.unit) }) && Calendar.current.isDate(from, inSameDayAs: to) ? "Time" : nil
        }
        func show(_ name: String, input: String, _ place: (zone: String, name: String, said: Bool)?, title: String, headline: String, reason: String) -> Command? {
            var options = zoned(place), headline = headline
            if !many.isEmpty {
                options = ["cities": .string(many.map { "\($0.name)=\($0.zone)" }.joined(separator: ", "))]
                let what = literal ?? moments.first.map { _ in typedMoments.first.map(Self.capital) ?? "" } ?? "Time"
                headline = "\(what)\(places.first.map { " " + $0.name } ?? "") in \(SmartBox.list(many.map(\.name)))"
            }
            let counting = until ?? since
            if let counting { options["countIn"] = .string(counting.flatMap { Self.countNames[$0] } ?? "auto") }
            var found = action("time.unix", options, input: input, title: title, headline: Moment.named(headline), reason: reason)
            // "how long until friday" is answered by "3 days", "unix time for …" by the number of seconds, and a timestamp by its date.
            if let m = moments.first, m.countsWorkingDays { found?.correction = Moment.withoutWeekends }
            if !many.isEmpty { found?.answerFact = SmartBox.several(many.map(\.name)) }
            else if counting != nil { found?.answerFact = "How long " }
            else if unix, literal == nil { found?.answerFact = words.contains { $0.text == "milliseconds" } ? "Unix milliseconds" : "Unix seconds" }
            // "what day is 3 days after 30 december": the date and its day, unless only the day of the week was asked for.
            else if let m = moments.first, !m.offset.isEmpty, asked.contains("day"), !asked.contains("week"), !asked.contains("weekday"), !m.countsHours { found?.answerFact = "Date" }
            // "what day is the last friday of march": which one it is, not that it is a Friday.
            else if let m = moments.first, m.place != nil || m.countsWorkingDays, !m.hasClock, !m.countsHours { found?.answerFact = !asked.isDisjoint(with: ["hour", "time", "clock"]) ? "Time" : asked.contains("week") || asked.contains("weekday") ? "Day" : "Date" }
            else { found?.answerFact = Self.timePart(asked, isStamp: literal != nil) ?? clockFact(isNow: input == "now", hasPlace: place != nil) }
            return command(name, found, exact: true)
        }

        if let literal {
            guard words.count > 1, moments.isEmpty, between == nil, places.count <= 1 || !places[0].said else { return nil }
            // A nine-digit number with only "to" or "of" beside it says nothing; "what is", "when", a place or "date" does.
            let place = places.last
            if until != nil || since != nil { return show("time", input: literal, place, title: "Date & time", headline: "Time \(until != nil ? "until" : "since") \(literal)", reason: "A Unix timestamp") }
            return show("time", input: literal, place, title: place.map { "Time in \($0.name)" } ?? "Date & time", headline: place.map { "\(literal) in \($0.name)" } ?? "\(literal) as a date", reason: "A Unix timestamp")
        }
        // "how many hours between 9am and 5:30pm", "how long is it from 1 march to 3 june", "days from today until friday".
        // "how many working days until christmas": from today.
        if until == .some(.some(Moment.workingDay)), moments.count == 1, places.isEmpty { return span(Moment(dayOffset: 0), moments[0], in: Moment.workingDay, headline: "Working days until \(typedMoments[0])") }
        if moments.count == 2 {
            guard between != nil || until != nil || since != nil, places.isEmpty else { return nil }
            return span(moments[0], moments[1], in: (between ?? nil) ?? (until ?? nil) ?? (since ?? nil), headline: "From \(typedMoments[0]) to \(typedMoments[1])")
        }
        guard between == nil else { return nil }
        guard moments.count <= 1 else { return nil }
        guard let moment = moments.first, let range = momentRange else {
            guard gate, until == nil, since == nil, places.count <= 1, many.isEmpty || places.isEmpty else { return nil }
            // "week", "ISO 8601", "to readable dates": words about time that ask for nothing.
            if places.isEmpty, many.isEmpty, !unix {
                let asks = words.contains { ["what", "current", "currently", "now", "show", "tell", "give", "get", "local", "exact"].contains($0.text) }
                guard asks || words.count == 1 && ["time", "date", "timestamp", "datetime"].contains(sentence.typed(0).lowercased()) else { return nil }
            }
            // "date of the …" never gets here; "what is the" has no gate. A place without "in" needs the word "time" beside it.
            let place = places.last
            let headline = place.map { "\(unix ? "Unix time" : readable && !words.contains { $0.text == "time" } ? "Date" : "Time") in \($0.name)" } ?? (unix ? "Unix time now" : Self.timePart(asked, isStamp: false).map { ["Date", "Day"].contains($0) ? "Today" : "\($0) today" } ?? "Current time")
            return show("now", input: "now", place, title: place.map { "Time in \($0.name)" } ?? "Current time", headline: headline, reason: "The time right now in every format")
        }

        let typed = sentence.typed(range)
        // "15:00 utc in new york": the first zone says what the time means, the second where to read it.
        let source = places.count == 2 ? places[0] : places.first.flatMap { $0.said ? nil : $0 }
        let target = places.count == 2 ? places[1] : places.first.flatMap { $0.said ? $0 : nil }
        // "unix time for 1 jan 2027 in utc": a date without a time of day belongs to the zone it is asked in.
        // "2 hours after 3:45pm in new york" happens there from beginning to end.
        let zone = (source ?? (moment.hasClock && !moment.isAnchored ? nil : target)).flatMap { TimeZone(identifier: $0.zone) } ?? .current
        // "today" by itself, or "today in tokyo", is the date as it is now.
        if many.isEmpty || moment.isNow, moment.isNow || range.count == 1 && words[range.lowerBound].text == "today" && until == nil && since == nil && !unix {
            if words.count == 1 || places.isEmpty { return show("now", input: "now", nil, title: "Current time", headline: unix ? "Unix time now" : "Current time", reason: "The time right now in every format") }
            guard let place = places.last, places.count == 1 else { return nil }
            return show("now", input: "now", place, title: "Time in \(place.name)", headline: "Time in \(place.name)", reason: "The time right now in every format")
        }
        guard let date = moment.date(in: zone, upcoming: until != nil, passed: since != nil) else { return nil }
        // A lone weekday, month or ISO date is data or a word, not a request.
        if words.count == range.count, !moment.standsAlone { return nil }
        let input: String
        if moment.isRelative { input = String(Int(date.timeIntervalSince1970)) } else {
            let f = ISO8601DateFormatter()
            f.timeZone = zone
            input = f.string(from: date)
        }
        let headline: String
        if let counting = until ?? since {
            headline = "\(counting.flatMap { Self.countNames[$0] }.map(Self.capital) ?? "Time") \(date < Date() ? "since" : "until") \(typed)"
        }
        else if let target, target.name != source?.name, moment.hasClock || !moment.offset.isEmpty { headline = "\(Self.capital(typed))\(source.map { " \($0.name)" } ?? "") in \(target.name)" }
        else if unix { headline = "Unix time for \(typed)" }
        else if readable, moment.offset.isEmpty, moment.place == nil, let part = Self.timePart(asked, isStamp: false), part != "Date" { headline = "\(part == "Day" ? "Day of the week" : part) for \(typed)" }
        else { headline = Self.capital(typed) }
        return show("date", input: input, target ?? source, title: moment.isRelative ? Self.capital(typed) : "Date & time", headline: headline,
                    reason: moment.isRelative ? "Counted from now, in every format" : "A date in words, in every format")
    }

    /// From one moment to the other, in the unit that was asked for.
    private func span(_ a: Moment, _ b: Moment, in unit: Calendar.Component?, headline: String) -> Command? {
        guard let s = Moment.span(a, b, in: .current) else { return nil }
        if unit == Moment.workingDay {
            guard s.inDays else { return nil }
            let f = Date.ISO8601FormatStyle(timeZone: .current).year().month().day()
            var found = action("math.calc", [:], input: "working days from \(min(s.from, s.to).formatted(f)) to \(max(s.from, s.to).formatted(f))", title: "Working days", headline: Moment.named(headline), reason: "Counted on the calendar")
            found?.correction = "Both days and public holidays counted, weekends left out"
            return command("time", found, exact: true)
        }
        let days = abs(Moment.days(from: s.from, to: s.to, in: .current))
        if unit == .month || unit == .year {
            // Months differ in length, so these are counted on the calendar and not worked out from the days.
            guard s.inDays else { return nil }
            let f = Date.ISO8601FormatStyle(timeZone: .current).year().month().day()
            return command("time", action("math.calc", [:], input: "from \(min(s.from, s.to).formatted(f)) to \(max(s.from, s.to).formatted(f)) in \(unit == .month ? "months" : "years")", title: "Time between", headline: Moment.named(headline), reason: "Counted on the calendar"), exact: true)
        }
        let seconds = Int(abs(s.to.timeIntervalSince(s.from)).rounded())
        let input = s.inDays ? "\(days) days" : seconds % 60 == 0 ? "\(seconds / 60) minutes" : "\(seconds) seconds"
        let asked = unit ?? (s.inDays ? .day : nil)
        let names: [Calendar.Component: String] = [.second: "seconds", .minute: "minutes", .hour: "hours", .day: "days", .weekOfYear: "weeks"]
        var options: OptionValues = ["kind": .string("duration")]
        if let name = asked.flatMap({ names[$0] }) { options["to"] = .string(name) }
        var found = action("convert.units", options, input: input, title: "Time between", headline: Moment.named(headline), reason: s.inDays ? "Counted from one date to the other" : "Counted from one time to the other")
        found?.answerFact = asked.flatMap { names[$0] }.map(Self.capital)
        return command("span", found, exact: true)
    }

    static func capital(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

    /// The units a wait is counted in, as the date tool names them.
    private static let countNames: [Calendar.Component: String] = [.minute: "minutes", .hour: "hours", .day: "days", .weekOfYear: "weeks", .month: "months"]

    /// The part of a date the question names: "what week number is it", "what day is 25 december".
    /// Only the words around the moment count: "1 day after 30 december" does not ask for a day of the week.
    private static func timePart(_ said: Set<String>, isStamp: Bool) -> String? {
        if said.contains("weekday") || said.contains("day"), !said.contains("number") { return "Day" }
        if said.contains("week") { return "ISO week" }
        if said.contains("day") { return "Day of the year" }
        if !said.isDisjoint(with: ["iso", "iso8601", "iso-8601", "rfc3339"]) { return "ISO 8601 (UTC)" }
        // A timestamp "as a date" is wanted with its time.
        return said.contains("date") && !said.contains("time") && !isStamp ? "Date" : nil
    }

    // MARK: Schedules

    /// "every 5 minutes cron", "cron for weekdays at 9am", "crontab every monday at 18:30".
    func schedule() -> Command? {
        guard let expression = cronExpression() else { return nil }
        var found = action("cron.parse", [:], input: expression, title: "Cron schedule", detail: expression, headline: "Cron expression", reason: "Written from your words")
        found?.answerFact = "Expression"
        return command("cron", found, exact: true)
    }

    // MARK: Sizes, durations, CSS units

    private enum Measure: Sendable { case noise, asks, base }
    private static let measureWords = Lexicon<Measure>([
        ("what|is|are|in|to|into|as|a|an|there|of|the|equal|equals|me|does|do|have|has|worth|at|with|using|font|size|when|root|if|it|one|and|from", .noise), ("how many|much|big|long|large", .asks), ("convert|turn|change", .asks), ("give|get|show|tell me?", .asks), ("base|root", .base),
    ])
    func measure() -> Command? {
        var value: (number: Double, unit: Command.Unit, typed: String)?, others: [Command.Unit] = [], base: Double?, asked = false, wantsBase = false, special: String?, i = 0
        while i < words.count {
            guard !words[i].isData else { return nil }
            let text = words[i].text.replacingOccurrences(of: ",", with: "")
            if let c = text.utf8.first, (48...57).contains(c), let n = Double(text) {
                if wantsBase { base = n; wantsBase = false; i += 1; if i < words.count, words[i].text == "px" { i += 1 }; continue }
                guard value == nil, i + 1 < words.count, let u = Command.unit(words[i + 1].text) else { return nil }
                value = (n, u, sentence.typed(i))
                i += 2
            } else if value == nil, let days = ["leap": 366.0, "common": 365.0][words[i].text], i + 1 < words.count, ["year", "years"].contains(words[i + 1].text), let u = Command.unit("day") {
                // "how many seconds in a leap year"
                value = (days, u, String(Int(days))); special = "a \(words[i].text) year"; i += 2
            } else if let u = Command.unit(words[i].text) {
                // "how many seconds in a day": a unit after "a" is one of them.
                if value == nil, i > 0, ["a", "an", "one"].contains(words[i - 1].text) { value = (1, u, "1") } else { others.append(u) }
                i += 1
            } else if let m = Self.measureWords.match(words, at: i) {
                switch m.meaning {
                case .noise: break
                case .asks: asked = true
                case .base: wantsBase = true
                }
                i += m.length
            } else { return nil }
        }
        // "how many mb in gb": the first is asked for, the second is one of them.
        if value == nil, others.count >= 2, asked, let last = words.indices.last, last > 0, others.count == 2 || words[last - 1].text == "in" { value = (1, others.removeLast(), "1") }
        guard let value, others.allSatisfy({ $0.family == value.unit.family }), !wantsBase else { return nil }
        guard !others.isEmpty || asked || words.contains(where: { $0.text == "what" }) else { return nil }
        guard base == nil || value.unit.family == .css && (8...32).contains(base ?? 0) else { return nil }
        let typedUnit = value.unit.family == .duration ? value.unit.name : value.unit.symbol
        let one = value.number == 1 && ["seconds", "minutes", "hours", "days", "weeks", "years", "milliseconds", "bytes", "bits"].contains(value.unit.name)
        let spaced = value.unit.family == .css ? "" : " "
        let said = special.map(Self.capital) ?? value.typed + spaced + (one ? String(value.unit.name.dropLast()) : value.unit.name)
        var headline = "\(said) in other units"
        let targets = others.reduce(into: [Command.Unit]()) { list, u in if !list.contains(where: { $0.symbol == u.symbol }) { list.append(u) } }
        // "90 minutes in hours and minutes" is one length in two units; "in hours and seconds" is two answers.
        let together = value.unit.family == .duration ? Quantity.together(targets.compactMap { Quantity.unit($0.symbol, in: .duration) }) : nil
        if !targets.isEmpty { headline = "\(said) in \(SmartBox.list(targets.map(\.name)))" }
        let input = "\(value.typed.replacingOccurrences(of: ",", with: ""))\(spaced)\(typedUnit)"
        let id = value.unit.family == .bytes ? "convert.bytesize" : "convert.units"
        var options: OptionValues = [:]
        if value.unit.family == .css { options["kind"] = .string("css"); if let base { options["baseFont"] = .int(Int(base)) } }
        // "how many seconds is 90 minutes": the converter leads with the unit that was named.
        if let target = targets.first {
            options["to"] = .string(value.unit.family == .bytes ? target.symbol : targets.map(\.symbol).joined(separator: ", "))
            if value.unit.family == .bytes, targets.count > 1 { options["also"] = .string(targets.dropFirst().map(\.symbol).joined(separator: ", ")) }
        }
        var found = action(id, options, input: input, title: value.unit.family == .bytes ? "Size" : value.unit.family == .css ? "CSS units" : value.unit.family == .rate ? "Data rate" : "Duration", headline: headline, reason: "In every unit")
        if targets.count > 1 { found?.answerFact = together ?? SmartBox.several(targets.map(Self.row)) }
        return command("units", found, exact: true)
    }

    /// The name of a unit's row in the converters.
    private static func row(_ u: Command.Unit) -> String {
        switch u.family {
        case .bytes: ["bytes", "bits"].contains(u.symbol) ? capital(u.symbol) : u.symbol
        case .css: ["rem", "em"].contains(u.symbol) ? u.symbol + " (" : u.symbol
        case .duration: Quantity.unit(u.symbol, in: .duration)?.label ?? capital(u.name)
        case .rate: u.symbol == "bps" ? "bit/s" : u.symbol.hasSuffix("bps") ? "\(u.symbol.prefix(1).uppercased())bit/s" : u.name
        }
    }

    // MARK: Number bases

    private enum Base: Sendable { case noise, asks, base(Int), wantsBase }
    private enum BaseRole: Sendable { case wanted, given, unsaid }
    private static let baseWords = Lexicon<Base>([
        ("the|a|an|number|value|of|for|representation|form|notation|me|this|equal|equals|and|integer|please|it", .noise), ("look|looks like?", .noise), ("like|written|represented|represent|expressed|be|would|does|do|how|you", .noise), ("version of", .noise), ("to a computer", .noise), ("normal|regular|ordinary|plain number|integer", .base(10)), ("what|is|convert|turn|change|show|give|get|write", .asks), ("to|in|into|as|from", .noise),
        ("hex", .base(16)), ("decimal|dec|denary", .base(10)), ("binary|bin", .base(2)), ("octal|oct", .base(8)), ("base", .wantsBase),
    ])
    func numberBase() -> Command? {
        // Every base that is named, in lists: "hex, octal and binary" is one. A list is what is wanted, or says what the number is.
        var lists: [(bases: [Int], at: Int, end: Int, role: BaseRole)] = []
        var literal: String?, literalAt = 0, asked = false, linked = false, i = 0
        while i < words.count {
            if let m = Self.baseWords.match(words, at: i) {
                switch m.meaning {
                case .noise: linked = linked || ["to", "in", "into", "as", "from", "of", "for"].contains(words[i].text)
                case .asks: asked = true
                case .base, .wantsBase:
                    var b = 10, length = m.length
                    if case .base(let known) = m.meaning { b = known } else {
                        guard i + 1 < words.count, let n = words[i + 1].number, (2...36).contains(n) else { return nil }
                        b = n; length = 2
                    }
                    let before = i > 1 && ["a", "an", "the"].contains(words[i - 1].text) ? i - 2 : i - 1
                    let role: BaseRole = switch before >= 0 ? words[before].text : "" {
                    case "to", "in", "into", "as": .wanted
                    case "from": .given
                    default: .unsaid
                    }
                    i += length
                    // "in binary and hex": hex goes on with the list, so it is wanted too. It once was taken for the base the
                    // number is written in, and 255 came out as 597.
                    // "in hex binary 1010" is another matter: there the second one belongs to the number.
                    let leads = i < words.count && Self.baseWords.match(words, at: i) == nil
                    if let last = lists.last, let link = sentence.link(i - length, after: last.end), link == .joined || last.role == .wanted && !leads {
                        if !last.bases.contains(b) { lists[lists.count - 1].bases.append(b) }
                        lists[lists.count - 1].end = i
                    } else { lists.append(([b], i - length, i, role)) }
                    continue
                }
                i += m.length
            } else {
                guard literal == nil, !words[i].isData else { return nil }
                literal = sentence.typed(i); literalAt = i; i += 1
            }
        }
        guard let literal, asked || linked || !lists.isEmpty else { return nil }
        var source: Int?, targets: [Int] = []
        for l in lists {
            // "hex of 255" asks for hex; "binary 1010" and "ff hex" say what the number is. A number is written in one base, so
            // two of them are always asked for.
            let asksFor = l.at < literalAt && l.end < words.count && ["of", "for", "value", "representation", "form", "version"].contains(words[l.end].text)
            var before = l.at - 1
            while before > 0, ["a", "an", "the", "in", "to", "as", "into"].contains(words[before].text) { before -= 1 }
            let goesOn = !targets.isEmpty && ["and", "&"].contains(words[max(before, 0)].text)
            if l.role == .wanted || l.role == .unsaid && (l.bases.count > 1 || asksFor || goesOn) {
                // "hex of 255 in binary": 255 may be the hex or the number whose hex is wanted.
                guard targets.isEmpty || goesOn else { return nil }
                targets += l.bases.filter { !targets.contains($0) }
            } else if source == nil, l.bases.count == 1, targets.isEmpty || l.role == .given || l.end == literalAt { source = l.bases[0] } else { return nil }
        }
        var digits = literal.lowercased().replacingOccurrences(of: "_", with: "").replacingOccurrences(of: ",", with: "")
        // "48656c6c6f from hex": every byte is a letter, so it is text and not a number of eleven digits.
        if source == 16, targets.isEmpty, digits.count >= 8, digits.count % 2 == 0, digits.allSatisfy(\.isHexDigit) {
            let d = Array(digits)
            if stride(from: 0, to: d.count, by: 2).allSatisfy({ (0x20...0x7E).contains(UInt8(String(d[$0...($0 + 1)]), radix: 16) ?? 0) }) { return nil }
        }
        let negative = digits.hasPrefix("-")
        if negative { digits.removeFirst() }
        let prefixes = ["0x": 16, "0b": 2, "0o": 8]
        var radix = source ?? 10
        if let p = prefixes[String(digits.prefix(2))], digits.count > 2, source == nil || source == p { radix = p; digits = String(digits.dropFirst(2)); source = nil }
        else if source == nil, UInt64(digits) == nil, UInt64(digits, radix: 16) != nil, targets.contains(where: { $0 != 16 }) { radix = 16; source = 16 }
        // "what is 1700000000" is a time, "what is 404" a status: a plain number needs a base in the question.
        else if source == nil, targets.isEmpty { return nil }
        guard let value = UInt64(digits, radix: radix), !negative || value <= UInt64(Int64.max) else { return nil }
        guard !targets.isEmpty || source != nil || radix != 10 else { return nil }
        var options: OptionValues = [:]
        if let source, source != 10 || !targets.isEmpty {
            if [2, 8, 10, 16, 32, 36].contains(source) { options["inputBase"] = .string(String(source)) } else { options["inputBase"] = .string("custom"); options["customBase"] = .int(source) }
        }
        let names = [2: "binary", 8: "octal", 10: "decimal", 16: "hex"]
        let into = targets.isEmpty ? [radix == 10 ? 16 : 10] : targets
        // "Binary 1010 in decimal": the title says how the digits were read, wherever that is not plain to see.
        let given = source.flatMap { $0 == 10 ? nil : Self.capital(names[$0] ?? "base \($0)") + " " } ?? ""
        let headline = "\(given)\(literal) in \(SmartBox.list(into.map { names[$0] ?? "base \($0)" }))"
        // The tool always shows the usual bases; another one has to be asked for.
        let rare = into.filter { ![2, 8, 10, 16, 32, 36].contains($0) }
        guard rare.count < 2 else { return nil }
        if let base = rare.first { options["showBase"] = .int(base) }
        var found = action("number.base", options, input: literal, title: "Number bases", headline: headline, reason: "In every base")
        found?.answerFact = SmartBox.several(into.map { [2: "Binary", 8: "Octal", 10: "Decimal", 16: "Hex"][$0] ?? "Base \($0)" })
        return command("base", found, exact: true)
    }

    // MARK: Colours

    static func isColour(_ s: String, tools: [String: AnyTool]) -> Bool {
        if s.hasPrefix("#") { return [4, 5, 7, 9].contains(s.count) && s.dropFirst().allSatisfy(\.isHexDigit) }
        guard s.utf8.count >= 3, s.utf8.count <= 80, s.first?.isLetter == true, !s.contains("(") || s.contains(where: \.isNumber) else { return false }
        return ["red", "tan"].contains(s.lowercased()) || tools["color.convert"]?.detect(s) != nil
    }
    private enum Hue: Sendable { case noise, colour, space(String), contrast, palette(String), on }
    private static let hueWords = Lexicon<Hue>([
        ("what|is|the|a|an|of|for|this|convert|turn|change|show|give|get|make|me|to|in|into|as|from|value|code|css|does|look|like|between|with|it|please|format|version|equivalent|and|readable|legible|accessible|text|background|page|website|site|button|label|link|words|writing|person|users|user|someone|i|can|could|would|be|enough|good|ok|okay|fine|easy|hard|any|still|use|put|if|have", .noise), ("read|see", .noise), ("colour", .colour), ("hex colour|code|value?", .space("hex")),
        ("but? just? a? bit|little|touch|shade? lighter|darker|brighter|paler", .palette("tints")), ("rgb|rgba", .space("RGB")), ("hsl|hsla", .space("HSL")), ("hsb|hsv", .space("HSB")), ("cmyk", .space("CMYK")), ("oklch", .space("OKLCH")), ("oklab", .space("OKLab")), ("lab", .space("Lab")), ("display? p3", .space("Display P3")), ("swiftui", .space("SwiftUI")), ("tailwind", .space("Tailwind")),
        ("contrast ratio?", .contrast), ("wcag contrast?", .contrast), ("pass|passes|meet|meets wcag|aa|aaa|accessibility?", .contrast), ("aa|aaa|passes|pass|fail", .noise), ("on|against|vs|versus|over", .on), ("tint|shade", .palette("tints")), ("tints and shade", .palette("tints")), ("palette", .palette("tints")), ("complementary|harmony|harmonies|harmonious|matching", .palette("harmony")), ("tailwind? scale", .palette("scale")),
    ])
    /// "lighten #3b82f6 by 20%", "#3b82f6 at 50% opacity", "mix red and blue": another colour, made out of the one given.
    func shade() -> Command? {
        let text = sentence.source
        guard text.utf8.count <= 120, !text.contains(where: \.isNewline), case let low = text.lowercased(), ["lighte", "darke", "satur", "opacity", "opaque", "alpha", "mix ", "blend "].contains(where: low.contains) else { return nil }
        let tone = "(#[0-9a-f]{3,8}|(?:rgb|hsl|oklch)a?\\([^)]*\\)|[a-z]{3,20})", much = "(?:\\s+(?:by|with|to|at)?\\s*(\\d{1,3})\\s*(?:%|percent|pct))"
        let start = "(?i)^(?:please |can you |could you |make |give me |show me |what is |what's |i need |i want )*(?:the |a )?(?:colou?r )?", end = "(?:,?\\s+(?:please|pls|plz|thanks|thx))*[.?!]?$"
        func match(_ p: String) -> [String?]? {
            guard let regex = try? NSRegularExpression(pattern: start + p + end), let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
            return (1..<m.numberOfRanges).map { Range(m.range(at: $0), in: text).map { String(text[$0]) } }
        }
        func made(_ kind: String, _ colour: String?, _ amount: String?, _ said: String, with other: String? = nil) -> Command? {
            guard let colour, Self.isColour(colour, tools: tools), other.map({ Self.isColour($0, tools: tools) }) ?? true else { return nil }
            let n = amount.flatMap { Int($0) } ?? (kind == "mix" || kind == "opacity" ? 50 : 20)
            guard n <= 100 else { return nil }
            var options: OptionValues = ["adjust": .string(kind), "amount": .int(n)]
            if let other { options["mixWith"] = .string(other) }
            var a = action("color.convert", options, input: colour, title: "Colour", headline: said.replacingOccurrences(of: "$", with: "\(n)%"), reason: "In every colour space")
            a?.answerFact = "HEX"
            return command("colour", a, exact: true)
        }
        let kinds = [("lighten", "lighter"), ("darken", "darker"), ("saturate", "more saturated"), ("desaturate", "less saturated")]
        for (verb, form) in kinds {
            if let m = match("\(verb)\\s+(?:the colou?r )?\(tone)\(much)?") { return made(verb, m[0], m[1], "\(m[0] ?? ""), $ \(form)") }
            if let m = match("\(tone)\\s+(\\d{1,3})\\s*(?:%|percent)\\s+\(form)") ?? match("\(tone)\\s+\(form)\(much)") { return made(verb, m[0], m[1], "\(m[0] ?? ""), $ \(form)") }
            if let m = match("(\\d{1,3})\\s*(?:%|percent)\\s+\(form)\\s+(?:version of |than |shade of )?\(tone)") { return made(verb, m[1], m[0], "\(m[1] ?? ""), $ \(form)") }
        }
        if let m = match("\(tone)\\s+(?:at|with|in)\\s+(\\d{1,3})\\s*(?:%|percent)\\s+(?:opacity|alpha|opaque)") ?? match("\(tone)\\s+(?:at|with|and)\\s+(?:an? )?(?:opacity|alpha)\\s+(?:of |at )?(\\d{1,3})\\s*(?:%|percent)") { return made("opacity", m[0], m[1], "\(m[0] ?? "") at $ opacity") }
        if let m = match("(?:mix|blend)\\s+(?:of )?\(tone)\\s+(?:and|with|into|&|\\+)\\s+\(tone)\(much)?") { return made("mix", m[0], m[2], "\(m[0] ?? "") mixed with $ \(m[1] ?? "")", with: m[1]) }
        return nil
    }
    func colour() -> Command? {
        var found: [String] = [], spaces: [String] = [], spacesEnd = 0, isAsked = false, saysColour = false, contrast = false, palette: String?, i = 0
        while i < words.count {
            guard !words[i].isData else { return nil }
            // "rgb 255 0 0"
            if words[i].text == "rgb", i + 3 < words.count, case let parts = words[(i + 1)...(i + 3)].compactMap(\.number), parts.count == 3, parts.allSatisfy({ $0 <= 255 }) {
                found.append("rgb(\(parts[0]), \(parts[1]), \(parts[2]))"); i += 4
                continue
            }
            let typed = sentence.typed(i)
            // "grey #999" is one colour, with its name.
            if i + 1 < words.count, sentence.typed(i + 1).hasPrefix("#"), typed.first?.isLetter == true, Self.isColour(typed, tools: tools) { i += 1; continue }
            if typed.hasPrefix("#") || typed.contains("("), Self.isColour(typed, tools: tools) { found.append(typed); i += 1; continue }
            if let m = Self.hueWords.match(words, at: i) {
                switch m.meaning {
                case .noise: break
                case .colour: saysColour = true
                case .space(let s):
                    // "in rgb and hsl": both. In "hex to rgb" the first one only says what the value is.
                    var k = i - 1
                    while k > 0, ["a", "an", "the"].contains(words[k].text) { k -= 1 }
                    let leads = k >= 0 && ["to", "in", "into", "as"].contains(words[k].text)
                    if !spaces.isEmpty, let link = sentence.link(i, after: spacesEnd), link == .joined || isAsked { if !spaces.contains(s) { spaces.append(s) } }
                    else if isAsked, leads { return nil } else { spaces = [s]; isAsked = leads }
                    spacesEnd = i + m.length
                case .contrast: contrast = true
                case .on: contrast = contrast || !found.isEmpty
                case .palette(let p): palette = p
                }
                i += m.length
            } else if Self.isColour(typed, tools: tools) { found.append(typed); i += 1 }
            // "hex to rgb fff": bare digits are a colour when the sentence says hex.
            else if [3, 6, 8].contains(typed.count), typed.allSatisfy(\.isHexDigit), !spaces.isEmpty { found.append("#" + typed); i += 1 }
            else { return nil }
        }
        guard let first = found.first, found.count <= 2, words.count > 1 else { return nil }
        // "tomato soup" fails above; "what is orange" is not about colour unless it says so.
        let written = first.hasPrefix("#") || first.contains("(")
        guard written || !spaces.isEmpty || saysColour || contrast || palette != nil else { return nil }
        if found.count == 2 {
            guard contrast else { return nil }
            var ratio = action("color.convert", ["against": .string(found[1])], input: first, title: "Contrast", headline: "Contrast of \(first) on \(found[1])", reason: "WCAG contrast between the two")
            ratio?.answerFact = "Contrast vs "
            return command("colour", ratio, exact: true)
        }
        // "hex to rgb #fff": the last space named is the one wanted; the first one may only describe the value.
        var options: OptionValues = [:]
        if let palette, palette != "tints" { options["paletteKind"] = .string(palette) }
        let headline = palette.map { "\($0 == "harmony" ? "Harmonies" : $0 == "scale" ? "Colour scale" : "Tints and shades") of \(first)" } ?? (contrast ? "Contrast of \(first) on white" : spaces.isEmpty ? "Colour \(first)" : "\(written ? first : Self.capital(first)) in \(SmartBox.list(spaces))")
        var answer = action("color.convert", options, input: first, title: "Colour", headline: headline, reason: "In every colour space")
        answer?.answerFact = palette != nil ? "Palette" : contrast ? "Contrast vs " : SmartBox.several(spaces.map { ["hex": "HEX", "HSB": "HSB / HSV", "Lab": "CIELAB", "Tailwind": "Tailwind (nearest)"][$0] ?? $0 })
        return command("colour", answer, exact: true)
    }

    // MARK: Permissions, status codes, MIME types, cron expressions

    private enum Fact: Sendable { case noise, asks, mode, http, header, mime, cron, runs, version }
    private static let factWords = Lexicon<Fact>([
        ("the|a|an|of|for|this|to|in|as|is|me|on|it|that|do|does|at|will|be|and|its|my|from|are|octal|symbolic|numeric|notation|linux|file|files|unix", .noise), ("stand|stands|got|getting|get|see|seeing|keep|returns|returned", .asks), ("mean|means|explain|describe|what|when|show|tell|parse|read|meaning|which|decode|translate|convert", .asks), ("look up", .asks),
        ("permission|chmod|perms|mode|rwx", .mode), ("permission|chmod|perms|mode number|code|value|bits|digits", .mode), ("number|numbers|digits", .noise), ("rwx form|format|notation|letters|style", .mode), ("form", .noise), ("file permission", .mode), ("http|https status? codes|code?", .http), ("status codes|code?", .http), ("error codes|code?", .http), ("response codes|code", .http), ("code", .http), ("header|headers", .header),
        ("mime type|types?", .mime), ("contenttype", .mime), ("content|media type|types", .mime), ("file? extension|extensions", .mime), ("cron expression|schedule|string|syntax|line?", .cron), ("expression|schedule", .noise), ("next", .runs), ("run|runs|fire|fires|execute|times|dates", .runs),
    ])
    /// The codes in use: "code 128" is a barcode.
    private static let statuses = Set(100...103).union(200...208).union([226, 451]).union(300...308).union(400...431).union(500...511)

    func reference() -> Command? {
        var asked = false, mode = false, http = false, header = false, mime = false, runs = false, number: Int?, place: (zone: String, name: String, length: Int)?, rest: [Int] = [], cron: Range<Int>?, i = 0
        while i < words.count {
            guard !words[i].isData || words.count == 1 else { return nil }
            if cron == nil, let n = cronLength(at: i) { cron = i..<(i + n); i += n; continue }
            if let m = Self.factWords.match(words, at: i) {
                switch m.meaning {
                case .noise, .version, .cron: break
                case .asks: asked = true
                case .mode: mode = true
                case .http: http = true
                case .header: header = true
                case .mime: mime = true
                case .runs: runs = true
                }
                i += m.length
            } else if cron != nil, let p = SmartBox.Places.match(words, at: i) { place = p; i += p.length }
            else if runs, cron == nil, let n = words[i].number, number == nil, i + 1 < words.count, ["run", "runs", "times", "dates"].contains(words[i + 1].text) { number = n; i += 1 }
            else { rest.append(i); i += 1; if rest.count > 1 { return nil } }
        }
        if let cron {
            guard cron.count < words.count, rest.isEmpty else { return nil }
            let expression = sentence.typed(cron)
            var options: OptionValues = [:]
            if let number { options["count"] = .int(min(max(number, 1), 50)) }
            if let place { options["timeZone"] = .string(place.zone) }
            var found = action("cron.parse", options, input: expression, title: "Cron schedule", headline: runs ? "\(number.map { "Next \($0) runs" } ?? "Next run") of \(expression)" : "What \(expression) means", reason: "In words, with the next runs")
            if runs { found?.answerFact = (number ?? 1) > 1 ? SmartBox.allRuns : "Next run" }
            return command("cron", found, exact: true)
        }
        guard rest.count == 1, words.count > 1 else { return nil }
        let typed = sentence.typed(rest[0]), lower = typed.lowercased()
        let bits = typed.allSatisfy({ "rwxsStT-".contains($0) }) && (typed.count == 9 || typed.count == 10) || typed.count == 10 && "dl-".contains(typed.first ?? " ") && typed.dropFirst().allSatisfy { "rwxsStT-".contains($0) }
        let octal = (3...4).contains(typed.count) && typed.allSatisfy { ("0"..."7").contains($0) }
        if bits || mode && (octal || typed.contains(where: { "+=".contains($0) }) && typed.allSatisfy { "ugoarwxXst+-=,".contains($0) }) {
            // "chmod 755" by itself is a command someone pasted; it is recognised as one.
            guard words.count > 2 || !words.contains(where: { $0.text == "chmod" }) else { return nil }
            var found = action("chmod.calc", [:], input: typed, title: "Permissions", headline: "Permissions \(typed)", reason: "Who may read, write and run")
            found?.answerFact = words.contains { ["octal", "numeric"].contains($0.text) || bits && ["number", "numbers", "digits", "code", "value", "bits"].contains($0.text) } ? "Octal" : words.contains { $0.text == "symbolic" } ? "Symbolic" : asked ? "Meaning" : nil
            return command("chmod", found, exact: true)
        }
        if let n = words[rest[0]].number, typed.count == 3, Self.statuses.contains(n) || words.contains(where: { ["http", "status"].contains($0.text) }) && (100...599).contains(n), http || asked, !mode, !mime {
            return command("http", action("http.reference", [:], input: typed, title: "HTTP status", headline: "HTTP status \(typed)", reason: "What the status code means"), exact: true)
        }
        if header, tools["http.reference"]?.detect(typed) != nil {
            return command("http", action("http.reference", [:], input: typed, title: "HTTP header", headline: "The \(typed) header", reason: "What the header does"), exact: true)
        }
        if mime {
            let known = ["markdown": "md", "javascript": "js", "typescript": "ts", "python": "py", "text": "txt", "jpeg": "jpg"]
            let ext = lower.hasPrefix(".") ? String(lower.dropFirst()) : known[words[rest[0]].text] ?? lower
            // Without a dot it has to be a type the system knows: "MIME type lookup" is a label.
            if !lower.contains("/"), !lower.hasPrefix("."), UTType(filenameExtension: ext).map(\.isDynamic) ?? true { return nil }
            guard lower.contains("/") || (1...6).contains(ext.count) && ext.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
            let asExtension = !lower.contains("/")
            return command("mime", action("mime.lookup", [:], input: asExtension ? "." + ext : lower, title: "MIME type", headline: asExtension ? "MIME type of .\(ext)" : "Files of type \(lower)", reason: "From the system and the common list"), exact: true)
        }
        return nil
    }

    /// How many words from `i` make a cron expression.
    private func cronLength(at i: Int) -> Int? {
        guard let first = sentence.typed(i).first, first.isNumber || "*@".contains(first), let tool = tools["cron.parse"] else { return nil }
        for n in [7, 6, 5, 1] where i + n <= words.count && (n > 1 || first == "@") {
            guard (i..<(i + n)).allSatisfy({ !words[$0].isData && !sentence.typed($0).contains(":") }) else { continue }
            if tool.detect(sentence.typed(i..<(i + n))) != nil { return n }
        }
        return nil
    }

    // MARK: Networks

    private static let netWords = Lexicon<Bool>([
        ("what|how|many|is|are|the|a|an|of|for|this|in|does|do|there|show|give|get|me|explain|calculate|work|out|parse|tell|about|to|and|it|contain|contains|have|has|cover|belong|fit|fall|inside|within|part|which|convert|split|broadcast|gateway|first|last|total|number|available|per|all|info|details", false),
        ("ip|ips|host|hosts|address|subnet|subnets|network|netmask|mask|cidr|range|block|usable", true), ("subnet|network mask", true),
    ])
    func network() -> Command? {
        var found: [String] = [], said = false, i = 0
        while i < words.count {
            let typed = sentence.typed(i)
            if !words[i].isData, isAddress(typed) { found.append(typed); i += 1 } else if let m = Self.netWords.match(words, at: i) { said = said || m.meaning; i += m.length } else { return nil }
        }
        guard let first = found.first, words.count > found.count, found.count <= 2 else { return nil }
        if found.count == 2 {
            // "is 10.0.0.5 in 10.0.0.0/22"; or an address and its mask.
            if found[1].hasPrefix("255.") { return command("net", action("cidr.calc", [:], input: "\(first) \(found[1])", title: "Subnet", headline: "Subnet \(first)", reason: "Range, mask and hosts"), exact: true) }
            let (ip, block) = first.contains("/") && !found[1].contains("/") ? (found[1], first) : (first, found[1])
            guard block.contains("/") else { return nil }
            return command("net", action("cidr.calc", [:], input: "\(ip) in \(block)", title: "Subnet", headline: "Is \(ip) in \(block)?", reason: "Checks one address against the block"), exact: true)
        }
        guard said || ["what", "explain", "how"].contains(words[0].text) else { return nil }
        // "convert mask 255.255.240.0 to cidr": the mask of a network, not an address in one.
        if words.contains(where: { ["mask", "netmask", "cidr", "prefix"].contains($0.text) }), first.hasPrefix("255."), !first.contains("/") {
            let bits = first.split(separator: ".").compactMap { UInt8($0) }.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            if ~bits & (~bits &+ 1) == 0 {
                var a = action("cidr.calc", [:], input: "/\(bits.nonzeroBitCount)", title: "Subnet", headline: "\(first) is a /\(bits.nonzeroBitCount)", reason: "The mask as a prefix")
                a?.answerFact = "Prefix"
                return command("net", a, exact: true)
            }
        }
        func says(_ any: String...) -> Bool { words.contains { any.contains($0.text) } }
        let part: (row: String, name: String)? = says("many", "number", "total") ? says("host", "hosts", "usable") ? ("Usable hosts", "Usable hosts in") : ("Total addresses", "Addresses in")
            : says("netmask", "mask") ? ("Netmask", "Netmask of") : says("broadcast") ? ("Broadcast", "Broadcast address of") : says("first", "gateway") ? ("First host", "First host in") : says("last") ? ("Last host", "Last host in") : nil
        var answer = action("cidr.calc", [:], input: first, title: "Subnet", headline: part.map { "\($0.name) \(first)" } ?? (first.contains("/") ? "Subnet \(first)" : "Address \(first)"), reason: "Range, mask and hosts")
        answer?.answerFact = part?.row
        return command("net", answer, exact: true)
    }
    private func isAddress(_ s: String) -> Bool {
        let parts = s.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count <= 2, parts.count == 1 || Int(parts[1]).map({ (0...128).contains($0) }) == true else { return false }
        let ip = parts[0]
        let octets = ip.split(separator: ".", omittingEmptySubsequences: false)
        if octets.count == 4 { return octets.allSatisfy { UInt8($0) != nil } }
        return ip.count(where: { $0 == ":" }) >= 2 && ip.utf8.count <= 45 && ip.allSatisfy { $0.isHexDigit || $0 == ":" } && (ip.contains("::") || ip.count(where: { $0 == ":" }) == 7)
    }

    // MARK: Versions

    private static let versionWords = Lexicon<Bool>([
        ("what|is|are|the|a|of|and|or|to|than|with|between|does|which|one|version|versions|semver|these|if|for|in|me|it|after|from|package", false),
        ("compare|vs|versus|against|newer|older|newest|latest|highest|lowest|greater|bigger|higher|lower|less|later|earlier|sort|order|satisfy|satisfies|match|matches|difference|next|bump|major|minor|patch|equal|range|allow|allows|explain|mean|means|parse|check|include|includes", true),
    ])
    func versions() -> Command? {
        var found: [String] = [], range: String?, said = false, i = 0
        while i < words.count {
            let typed = sentence.typed(i)
            if !words[i].isData, Self.isVersion(typed) { found.append(typed); i += 1 }
            else if range == nil, !words[i].isData, let c = typed.first, "^~<>=".contains(c), Self.isVersion(String(typed.drop { "^~<>=".contains($0) })) { range = typed; i += 1 }
            else if let m = Self.versionWords.match(words, at: i) { said = said || m.meaning; i += m.length } else { return nil }
        }
        guard said else { return nil }
        if let range {
            guard !found.isEmpty || words.contains(where: { ["what", "explain"].contains($0.text) }) else { return nil }
            let headline = found.isEmpty ? "What \(range) allows" : found.count == 1 ? "Does \(found[0]) satisfy \(range)?" : "Versions that satisfy \(range)"
            return command("semver", action("semver.compare", ["mode": .string("range"), "range": .string(range)], input: found.isEmpty ? range : found.joined(separator: "\n"), title: "Version range", headline: headline, reason: "Semantic versioning rules"), exact: true)
        }
        guard !found.isEmpty else { return nil }
        let headline = found.count == 1 ? "Version \(found[0])" : found.count == 2 ? "\(found[0]) and \(found[1]) compared" : "\(found.count) versions, in order"
        var answer = action("semver.compare", [:], input: found.joined(separator: "\n"), title: "Versions", headline: headline, reason: "Semantic versioning rules")
        // "next minor of 1.2.3"; "which is the lowest" of several.
        let bump = words.first { ["major", "minor", "patch"].contains($0.text) }?.text
        if found.count == 1, let bump, words.contains(where: { ["next", "bump"].contains($0.text) }) { answer?.answerFact = "Next \(bump)"; answer?.headline = "Next \(bump) version after \(found[0])" }
        else if found.count > 1, words.contains(where: { ["lowest", "oldest"].contains($0.text) }) { answer?.answerFact = "Lowest" }
        return command("semver", answer, exact: true)
    }
    private static func isVersion(_ s: String) -> Bool {
        let t = s.hasPrefix("v") ? s.dropFirst() : s[...]
        let core = t.prefix { $0.isNumber || $0 == "." }.split(separator: ".", omittingEmptySubsequences: false)
        guard core.count == 3, core.allSatisfy({ Int($0) != nil }) else { return false }
        let rest = t.drop { $0.isNumber || $0 == "." }
        return rest.isEmpty || "-+".contains(rest.first ?? " ") && rest.allSatisfy { $0.isLetter || $0.isNumber || ".-+".contains($0) }
    }
}

// MARK: - Dates in words

extension SmartBox {

    /// A moment as people write it: "tomorrow 9am", "1 jan 2027", "next friday", "2 weeks from now", "3 days ago".
    struct Moment: Sendable {
        var isNow = false
        var day: (year: Int?, month: Int, day: Int)?
        var weekday: Int?                       // 1 = Sunday
        var weekdayShift = 0                    // "next" 1, "last" -1
        var dayOffset: Int?                     // today 0, tomorrow 1
        var clock: (hour: Int, minute: Int, second: Int)?
        var offset: [(unit: Calendar.Component, count: Int)] = []
        var absolute: Date?
        var words = 0

        var hasClock: Bool { clock != nil || isNow || absolute != nil }
        /// Only a time: "3pm", with no date beside it.
        var saysNoDay: Bool { day == nil && absolute == nil }
        /// Counted from this moment, not a date someone named.
        var isRelative: Bool { !offset.isEmpty && day == nil && weekday == nil && dayOffset == nil && absolute == nil && clock == nil && place == nil }
        /// Enough of a date to be a request by itself. An ISO date is recognised as data anyway; "friday" is a word.
        var standsAlone: Bool { !offset.isEmpty || absolute == nil && !isISO && (isRelative || dayOffset != nil || words > 1 || clock != nil && words > 0) }
        var isISO = false
        /// "last friday of march": a day named by its place in a month.
        var place: Place?
        /// "quarter past 3".
        var isSpoken = false

        /// Nil when there is no such date. `upcoming` and `passed` settle what a day without a year, or a bare time, means:
        /// "how long until 3pm" asked at four is about tomorrow, "how long since friday" about the last one.
        func date(in zone: TimeZone, upcoming: Bool = false, passed: Bool = false, now: Date = Date()) -> Date? {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = zone
            var base = now
            if let absolute { base = absolute } else if isNow || isRelative {} else {
                var start = cal.startOfDay(for: now)
                if let day {
                    let year = day.year ?? cal.component(.year, from: now)
                    guard let d = cal.date(from: DateComponents(year: year, month: day.month, day: day.day)), cal.component(.day, from: d) == day.day else { return nil }
                    start = d
                    // "how long until 25 december", asked on the 26th, is about next year's.
                    if day.year == nil, upcoming, d < cal.startOfDay(for: now) { start = cal.date(byAdding: .year, value: 1, to: d) ?? d }
                    if day.year == nil, passed, d > now { start = cal.date(byAdding: .year, value: -1, to: d) ?? d }
                } else if let weekday {
                    let today = cal.component(.weekday, from: now)
                    var ahead = (weekday - today + 7) % 7
                    if weekdayShift > 0 || upcoming, ahead == 0 { ahead = 7 }
                    if weekdayShift < 0 || passed && weekdayShift == 0 { ahead = ahead == 0 ? -7 : ahead - 7 }
                    start = cal.date(byAdding: .day, value: ahead, to: start) ?? start
                } else if let place {
                    guard let d = place.date(in: cal, now: now, passed: passed) else { return nil }
                    start = d
                } else if let dayOffset { start = cal.date(byAdding: .day, value: dayOffset, to: start) ?? start }
                if let clock {
                    guard let at = cal.date(bySettingHour: clock.hour, minute: clock.minute, second: clock.second, of: start) else { return nil }
                    start = at
                    if day == nil, weekday == nil, dayOffset == nil, place == nil, let shift = upcoming && at <= now ? 1 : passed && at > now ? -1 : nil { start = cal.date(byAdding: .day, value: shift, to: at) ?? at }
                }
                base = start
            }
            for o in offset {
                if o.unit == Self.workingDay {
                    guard let next = Self.move(base, workingDays: o.count, in: cal) else { return nil }
                    base = next
                    continue
                }
                guard let next = cal.date(byAdding: o.unit, value: o.count, to: base) else { return nil }
                base = next
            }
            // Past the year 9999 no format has a way to write it.
            return (-62_135_596_800..<253_402_300_800).contains(base.timeIntervalSince1970) ? base : nil
        }

        // MARK: Reading

        private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        private static let monthNames = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
        static func month(_ w: String) -> Int? { (monthNames.firstIndex(of: w) ?? months.firstIndex(of: w) ?? (w == "sept" ? 8 : nil)).map { $0 + 1 } }
        private static let days: [String: Int] = ["sunday": 1, "sun": 1, "monday": 2, "mon": 2, "tuesday": 3, "tue": 3, "tues": 3, "wednesday": 4, "wed": 4, "thursday": 5, "thu": 5, "thur": 5, "thurs": 5, "friday": 6, "fri": 6, "saturday": 7, "sat": 7]
        static func weekday(_ w: String) -> Int? { days[w] }
        /// "Last friday of march" → "Last Friday of March", for a title.
        static func named(_ s: String) -> String {
            s.split(separator: " ", omittingEmptySubsequences: false).map { w in
                w.first?.isLowercase == true && w != "may" && w.count > 3 && (days[String(w)] != nil || monthNames.contains(String(w))) || w == "may" && s.contains(where: \.isNumber) ? capital(w) : String(w)
            }.joined(separator: " ")
        }
        private static func capital(_ w: Substring) -> String { w.prefix(1).uppercased() + w.dropFirst() }
        private static let units: [String: Calendar.Component] = [
            "second": .second, "seconds": .second, "sec": .second, "secs": .second, "s": .second, "minute": .minute, "minutes": .minute, "min": .minute, "mins": .minute, "hour": .hour, "hours": .hour, "hr": .hour, "hrs": .hour, "h": .hour,
            "day": .day, "days": .day, "week": .weekOfYear, "weeks": .weekOfYear, "month": .month, "months": .month, "year": .year, "years": .year,
        ]
        private static let named = Lexicon<(month: Int, day: Int)>([
            ("christmas|xmas day?", (12, 25)), ("christmas|xmas eve", (12, 24)), ("boxing day", (12, 26)), ("new year|years|year's day?", (1, 1)), ("new year|years|year's eve", (12, 31)), ("halloween", (10, 31)), ("valentine's|valentines day?", (2, 14)),
        ])

        /// "1st", "22nd", "15th".
        static func ordinal(_ w: String) -> Int? {
            guard w.count >= 3, ["st", "nd", "rd", "th"].contains(w.suffix(2)), let n = Int(w.dropLast(2)), (1...31).contains(n) else { return nil }
            return n
        }

        /// "9 am", "9:30am", "18:30", "noon". A bare number only where the caller knows it is an hour.
        static func clock(_ w: [Word], at i: Int, bare: Bool = false) -> (hour: Int, minute: Int, second: Int, length: Int)? {
            guard i < w.count, !w[i].isData else { return nil }
            var t = w[i].text, length = 1
            if t == "noon" || t == "midday" { return (12, 0, 0, 1) }
            if t == "midnight" { return (0, 0, 0, 1) }
            var half: String?
            for h in ["am", "pm"] where t.hasSuffix(h) && t.count > 2 { half = h; t = String(t.dropLast(2)) }
            if half == nil, i + 1 < w.count, ["am", "pm"].contains(w[i + 1].text) { half = w[i + 1].text; length = 2 }
            if half == nil, i + 1 < w.count, w[i + 1].text == "o'clock" { length = 2 } else if half == nil, !t.contains(":"), !bare { return nil }
            let parts = t.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
            guard (1...3).contains(parts.count), var hour = parts[0], !parts.contains(nil), t.components(separatedBy: ":").dropFirst().allSatisfy({ $0.count == 2 }) else { return nil }
            let minute = parts.count > 1 ? parts[1] ?? 0 : 0, second = parts.count > 2 ? parts[2] ?? 0 : 0
            if let half { guard (1...12).contains(hour) else { return nil }; hour = hour % 12 + (half == "pm" ? 12 : 0) }
            guard (0...23).contains(hour), (0...59).contains(minute), (0...59).contains(second) else { return nil }
            return (hour, minute, second, length)
        }

        /// The moment that starts at word `i`, taking as many words as make sense together.
        static func match(_ w: [Word], at start: Int) -> (moment: Moment, length: Int)? {
            var m = Moment(), i = start
            func text(_ k: Int) -> String { k < w.count && !w[k].isData ? w[k].text : "" }

            // "in 2 hours", "2 weeks from now", "3 days after 1 jan 2027": counted from a moment (SmartBoxDates).
            // "A quarter past 3pm" is no quarter of a year.
            if spokenClock(w, at: start) == nil, let sum = sum(w, at: start) { return sum }

            while i < w.count, !w[i].isData {
                // "at", "on", "the" and "of" join pieces, and only count when a piece follows.
                var j = i
                while ["at", "on", "the", "of"].contains(text(j)), j > start || text(j) != "of" { j += 1 }
                let t = text(j), nothing = m.day == nil && m.weekday == nil && m.dayOffset == nil && m.absolute == nil && !m.isNow && m.offset.isEmpty && m.place == nil
                if m.clock == nil, let c = spokenClock(w, at: j) { m.clock = (c.hour, c.minute, 0); m.isSpoken = true; i = j + c.length; continue }
                if nothing, let p = place(w, at: j) { m.place = p.place; i = j + p.length; continue }
                if nothing, m.clock == nil, ["next", "previous"].contains(t), let used = workingDays(w, at: j + 1) { m.offset = [(workingDay, t == "next" ? 1 : -1)]; i = j + 1 + used; break }
                if nothing, j < w.count, !w[j].isData, let d = SlashedDate.read(w[j].text)?.day { m.day = (d.year, d.month, d.day); i = j + 1; continue }
                if j == start, t == "now" { m.isNow = true; i = j + 1; break }
                if nothing, let d = ["today": 0, "tomorrow": 1, "yesterday": -1, "tonight": 0, "tmrw": 1][t] {
                    m.dayOffset = d; if t == "tonight", m.clock == nil { m.clock = (20, 0, 0) }
                    i = j + 1
                    if m.clock == nil, let c = ["morning": 9, "afternoon": 15, "evening": 18, "night": 20][text(i)] { m.clock = (c, 0, 0); i += 1 }
                    continue
                }
                if nothing, let n = named.match(w, at: j) { m.day = (nil, n.meaning.month, n.meaning.day); i = j + n.length; if let y = year(w, i) { m.day?.year = y; i += 1 }; continue }
                if nothing, ["next", "last", "this", "coming"].contains(t), let u = units[text(j + 1)], u != .second, t != "this", t != "coming" { m.offset = [(u, t == "next" ? 1 : -1)]; i = j + 2; break }
                if nothing, let d = days[["next", "last", "this", "coming"].contains(t) ? text(j + 1) : t] {
                    let shifted = ["next", "last", "this", "coming"].contains(t)
                    m.weekday = d; m.weekdayShift = t == "next" ? 1 : t == "last" ? -1 : 0; i = j + (shifted ? 2 : 1)
                    continue
                }
                // "1 jan 2027", "1st of march", "march 5th 2027", "march 2027".
                if m.day == nil, m.dayOffset == nil, j < w.count {
                    if let d = ordinal(t) ?? w[j].number.flatMap({ (1...31).contains($0) && t.count <= 2 ? $0 : nil }) {
                        let o = text(j + 1) == "of" ? j + 2 : j + 1
                        if let mo = month(text(o)) { m.day = (nil, mo, d); i = o + 1; if let y = year(w, i) { m.day?.year = y; i += 1 }; continue }
                    }
                    if let mo = month(t) {
                        if j + 1 < w.count, let d = ordinal(text(j + 1)) ?? w[j + 1].number.flatMap({ (1...31).contains($0) && text(j + 1).count <= 2 ? $0 : nil }) {
                            m.day = (nil, mo, d); i = j + 2; if let y = year(w, i) { m.day?.year = y; i += 1 }
                            continue
                        }
                        if let y = year(w, j + 1) { m.day = (y, mo, 1); i = j + 2; continue }
                    }
                    if nothing, let iso = iso(t) {
                        m.isISO = true
                        if let d = iso.absolute { m.absolute = d; i = j + 1; break }
                        m.day = iso.day; if let c = iso.clock { m.clock = c }
                        i = j + 1
                        continue
                    }
                }
                if m.clock == nil, let c = clock(w, at: j, bare: false) { m.clock = (c.hour, c.minute, c.second); i = j + c.length; continue }
                break
            }
            guard i > start else { return nil }
            m.words = i - start
            // "3:45pm plus 2 hours".
            return continued(m, w, at: i, from: start)
        }

        private static func year(_ w: [Word], _ i: Int) -> Int? {
            guard i < w.count, let y = w[i].number, w[i].text.count == 4, (1000...9999).contains(y) else { return nil }
            return y
        }

        /// "2027-01-01", "2027/01/01", "2027-01-01T10:00:00+01:00".
        private static func iso(_ t: String) -> (day: (year: Int?, month: Int, day: Int)?, clock: (hour: Int, minute: Int, second: Int)?, absolute: Date?)? {
            let u = Array(t.utf8)
            guard u.count >= 10, u[4] == u[7], u[4] == UInt8(ascii: "-") || u[4] == UInt8(ascii: "/") else { return nil }
            func int(_ r: Range<Int>) -> Int? { Int(String(decoding: u[r], as: UTF8.self)) }
            guard let y = int(0..<4), let m = int(5..<7), let d = int(8..<10), (1...12).contains(m), (1...31).contains(d) else { return nil }
            if u.count == 10 { return ((y, m, d), nil, nil) }
            guard u[10] == UInt8(ascii: "t") else { return nil }
            let f = ISO8601DateFormatter()
            let upper = t.uppercased()
            if let date = f.date(from: upper) { return (nil, nil, date) }
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = f.date(from: upper) { return (nil, nil, date) }
            guard u.count >= 16, u[13] == UInt8(ascii: ":"), let h = int(11..<13), let mi = int(14..<16), (0...23).contains(h), (0...59).contains(mi) else { return nil }
            return ((y, m, d), (h, mi, u.count >= 19 ? int(17..<19) ?? 0 : 0), nil)
        }
    }
}

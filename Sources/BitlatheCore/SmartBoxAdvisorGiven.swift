import Foundation

// What a request hands to a tool in words: "replace foo with bar" is a pattern and a replacement, "between 1 and 6" a range.
// Whether the tool then runs or is opened, nothing that was said has to be typed again.

extension SmartBox.Advisor {
    static func given(to tool: AnyTool, in request: String) -> OptionValues { Given.options(for: tool, in: request) }

    enum Given {
        static func options(for tool: AnyTool, in request: String) -> OptionValues {
            var options: OptionValues = [:]
            switch tool.id {
            case "regex.test":
                if let (from, to) = replacement(in: request) {
                    options["pattern"] = .string(NSRegularExpression.escapedPattern(for: from))
                    options["replacement"] = .string(NSRegularExpression.escapedTemplate(for: to))
                }
            case "random.number":
                if let m = request.firstMatch(of: /(?i)\b(?:between|from)\s+(-?\d+(?:\.\d+)?)\s*(?:and|to|-|–)\s*(-?\d+(?:\.\d+)?)/) {
                    options["low"] = .string(String(m.1))
                    options["high"] = .string(String(m.2))
                }
            case "password.hash":
                if let r = request.range(of: "\\$(?:2[aby]?|argon2\\w*|scrypt|7)\\$\\S+", options: .regularExpression) {
                    options["mode"] = .string("verify")
                    options["hash"] = .string(String(request[r]))
                }
            default: break
            }
            // "none repeated" is the switch "No repeats", "in uppercase" the switch "Uppercase".
            let said = Set(SmartBox.Advisor.tokens(request).map(SmartBox.Advisor.stem))
            for field in tool.optionFields where !field.advanced {
                guard case .toggle = field.kind, options[field.key] == nil else { continue }
                let label = SmartBox.Advisor.tokens(field.label), names = label.filter { !["no", "without", "keep", "use"].contains($0) }.map(SmartBox.Advisor.stem)
                guard !names.isEmpty, names.allSatisfy(said.contains) else { continue }
                let refuses = request.range(of: "(?i)\\b(?:no|not|none|without|never)\\b", options: .regularExpression) != nil
                if label.contains("no") || label.contains("without") { if refuses { options[field.key] = .bool(true) } } else if !refuses { options[field.key] = .bool(true) }
            }
            return options
        }

        private static let named = ["tab": "\t", "comma": ",", "space": " ", "semicolon": ";", "newline": "\n", "colon": ":", "dash": "-", "hyphen": "-", "underscore": "_", "dot": ".", "full stop": ".", "pipe": "|", "slash": "/", "nothing": ""]

        /// The two sides of "replace foo with bar" and "swap every tab for a comma".
        static func replacement(in request: String) -> (from: String, to: String)? {
            let side = "(\"[^\"]+\"|'[^']+'|“[^”]+”|`[^`]+`|[^\\s,]+)"
            guard let regex = try? NSRegularExpression(pattern: "\\b(?:replace|swap|substitute|switch)\\s+(?:(?:every|all|each|any|the)\\s+)*(?:(?:instances?|occurrences?) of\\s+)?" + side + "\\s+(?:with|for|by|to)\\s+(?:an?\\s+)?" + side, options: .caseInsensitive),
                  let m = regex.firstMatch(in: request, range: NSRange(request.startIndex..., in: request)), let a = Range(m.range(at: 1), in: request), let b = Range(m.range(at: 2), in: request) else { return nil }
            func value(_ s: String) -> String {
                let bare = s.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”`"))
                if bare != s { return bare }
                let word = s.lowercased()
                return named[word] ?? (word.hasSuffix("s") ? named[String(word.dropLast())] : nil) ?? s
            }
            let from = value(String(request[a])), to = value(String(request[b]))
            // "switch this to yaml" is about a format.
            guard !from.isEmpty, !to.isEmpty, !["this", "it", "these", "that", "them", "those", "to", "from"].contains(from.lowercased()) else { return nil }
            return (from, to)
        }

        /// A pattern or a template as it was said, for a title.
        static func plain(_ s: String) -> String {
            let bare = s.replacingOccurrences(of: "\\\\(.)", with: "$1", options: .regularExpression)
            return named.filter { $0.key.count > 2 && $0.value == bare }.keys.sorted().first ?? bare
        }
    }
}

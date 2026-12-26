import SwiftUI
import BitlatheCore

/// A tool's own screen: the page they all share, or a view of the tool's own.
public struct ToolScreen: View {
    @Bindable var session: ToolSession
    @State private var tabStops = TabStops()

    public init(session: ToolSession) { self.session = session }

    public var body: some View {
        Group {
            if let custom = ToolViewRegistry.builder(for: session.tool.id) { custom(session) } else { ToolPage(session: session) }
        }
        // Asked how small it can be, wrapping text answers with a column one letter wide and very tall, and the window
        // would believe it. The screen takes the room it is given.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
        .focusedSceneValue(\.toolSession, session)
        .environment(\.copyAnswer, { session.copyOutput() })
        .environment(\.tabStops, tabStops)
        .onAppear { session.resume() }
        .onDisappear { tabStops.drop(); session.pause() }
        .background(Surface.plain.color)
        .background(ReturnKey([.command, .shift], enabled: session.tool.io.input != .none && session.copyPayload != nil) { session.swapInputOutput() })
    }
}

/// The star, or the same as a line in a menu.
public struct FavouriteButton: View {
    let tool: AnyTool
    let inMenu: Bool
    @State private var isFavourite = false

    public init(tool: AnyTool, inMenu: Bool = false) { self.tool = tool; self.inMenu = inMenu }

    public var body: some View {
        let title = isFavourite ? "Remove from favourites" : "Add to favourites"
        Group {
            if inMenu { Button(title, systemImage: isFavourite ? "star.slash" : "star") { toggle() } } else {
                Button { toggle() } label: { Image(systemName: isFavourite ? "star.fill" : "star") }
                    .buttonStyle(.borderless)
                    .foregroundStyle(isFavourite ? Palette.star : Palette.subtle)
                    .help(title)
                    .accessibilityLabel(title)
            }
        }
        .task(id: tool.id) { isFavourite = (try? await DataStore.shared.favourites().contains(tool.id)) ?? false }
    }

    private func toggle() {
        isFavourite.toggle()
        let id = tool.id, on = isFavourite
        Task {
            try? await DataStore.shared.setFavourite(id, on)
            NotificationCenter.default.post(name: .bitlatheFavouritesChanged, object: nil)
        }
    }
}

public extension Notification.Name {
    static let bitlatheFavouritesChanged = Notification.Name("bitlathe.favouritesChanged")
    static let bitlathePipelinesChanged = Notification.Name("bitlathe.pipelinesChanged")
    static let bitlatheScriptsChanged = Notification.Name("bitlathe.scriptsChanged")
}

public enum HexDump {
    public static func dump(_ data: Data, bytesPerLine: Int = 16) -> String {
        var out = ""
        out.reserveCapacity(data.count * 4)
        let bytes = [UInt8](data)
        var offset = 0
        while offset < bytes.count {
            let chunk = bytes[offset..<min(offset + bytesPerLine, bytes.count)]
            out += String(format: "%08x  ", offset)
            var hex = ""
            for (i, b) in chunk.enumerated() {
                hex += String(format: "%02x ", b)
                if i == 7 { hex += " " }
            }
            out += hex.padding(toLength: bytesPerLine * 3 + 1, withPad: " ", startingAt: 0)
            out += " |"
            out += String(chunk.map { $0 >= 32 && $0 < 127 ? Character(UnicodeScalar($0)) : "." })
            out += "|\n"
            offset += bytesPerLine
        }
        return out
    }
}

// MARK: - Query bar

/// A filter line under a result, for tools with a `query` option (JSON: `$.user.id` or `.user.id`). Typing narrows
/// the result as you go; the keys of what is showing are offered as chips, so a document can be drilled into by
/// clicking. ⌘/ puts the cursor in it; Esc clears the query, then leaves the field.
public struct QueryBar: View {
    @Bindable var session: ToolSession
    @FocusState private var focused: Bool

    let column: CGFloat?
    /// `column`: what it lines up with, in the middle. The line above it runs from edge to edge.
    public init(session: ToolSession, column: CGFloat? = nil) { self.session = session; self.column = column }

    public static func applies(to tool: AnyTool) -> Bool {
        tool.optionFields.contains { field in
            if field.key == "query", case .text = field.kind { return true }
            return false
        }
    }

    private var query: String { session.option("query").stringValue }
    private var binding: Binding<String> {
        Binding(get: { query }, set: { session.setOption("query", .string($0)) })
    }
    private var placeholder: String {
        session.tool.id == "json.format" ? "Filter, for example $.user.id" : "Filter"
    }

    public var body: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: "line.3.horizontal.decrease.circle").foregroundStyle(query.isEmpty ? Palette.subtle : Palette.accent)
                .accessibilityHidden(true)
            TextField("", text: binding)
                .textFieldStyle(.plain)
                .placeholder(placeholder, isShown: query.isEmpty)
                .font(.system(.callout, design: .monospaced))
                .autocorrectionDisabled()
                .focused($focused)
                .frame(minWidth: 140, idealWidth: 220, maxWidth: query.isEmpty ? 260 : 360)
                .onExitCommand { if query.isEmpty { focused = false } else { binding.wrappedValue = "" } }
                .accessibilityLabel("Filter the result")
            if !query.isEmpty {
                Button { binding.wrappedValue = ""; focused = true } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(Palette.subtle).help("Clear the filter (Esc)")
            }
            let steps = Self.nextSteps(in: session.error == nil ? session.outputText : "")
            if !steps.isEmpty {
                Divider().frame(height: 14)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Space.xs) {
                        ForEach(steps, id: \.self) { step in
                            Button(step) { binding.wrappedValue = (query.isEmpty ? "$" : query) + step }
                                .buttonStyle(.plain)
                                .font(Typography.captionMono)
                                .padding(.horizontal, Space.sm).padding(.vertical, 2)
                                .background(Palette.raised, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
                                .help("Narrow to \((query.isEmpty ? "$" : query) + step)")
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            if !query.isEmpty, let matches = session.output?.metadata.first(where: { $0.label == "Matches" }), session.error == nil {
                Text(matches.value == "1" ? "1 match" : "\(matches.value) matches").font(.caption).foregroundStyle(Palette.subtle).monospacedDigit()
            }
            // Half a path is not a mistake yet, so this waits, and stays quiet. The last result stays up meanwhile.
            if let error = session.settledError, error.option == "query" {
                Text(error.message).font(.caption).foregroundStyle(Palette.subtle).lineLimit(1).help(error.hint ?? error.message)
            }
            Text("⌘/").font(.caption2.monospaced()).foregroundStyle(Palette.subtle)
                .help("Jump to the filter")
        }
        .frame(maxWidth: column ?? .infinity)
        .padding(.horizontal, column == nil ? Space.xl : 0)
        .frame(maxWidth: .infinity)
        .frame(height: Layout.optionBarHeight)
        .overlay(alignment: .top) { Rectangle().fill(Palette.edge).frame(height: 1) }
        .background(
            Button("Filter the result") { focused = true }.keyboardShortcut("/", modifiers: .command)
                .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
        )
    }

    /// The ways further into the JSON that is showing: `.key` for each key of an object (plain names only),
    /// `[0]` and `[*]` for an array. Nothing for scalars, large results, or text that is not JSON.
    static func nextSteps(in output: String) -> [String] {
        guard !output.isEmpty, output.utf8.count <= 256 * 1024, let data = output.data(using: .utf8),
              let value = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return [] }
        if let array = value as? [Any] { return array.isEmpty ? [] : ["[0]", "[*]"] }
        guard value is [String: Any] else { return [] }
        // JSONSerialization does not keep key order; read it from the text so chips follow the document.
        let keys = (value as? [String: Any] ?? [:]).keys.filter { $0.range(of: #"^[A-Za-z_][A-Za-z0-9_]*$"#, options: .regularExpression) != nil }
        let ordered = keys.sorted { (output.range(of: "\"\($0)\"")?.lowerBound ?? output.endIndex) < (output.range(of: "\"\($1)\"")?.lowerBound ?? output.endIndex) }
        return ordered.prefix(12).map { "." + $0 }
    }
}

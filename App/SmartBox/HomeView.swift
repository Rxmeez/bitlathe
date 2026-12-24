import SwiftUI
import BitlatheCore
import BitlatheUI

// MARK: - Empty state

struct HomeEmptyState: View {
    let model: SmartBoxModel
    /// The visible height, so a short page sits in the middle of the window instead of hugging the top.
    let minHeight: CGFloat
    let focus: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        ScrollView {
            VStack(spacing: Space.xl) {
                VStack(spacing: Space.sm) {
                    (Text("Paste ") + Text("anything").foregroundStyle(LinearGradient(colors: [Palette.accent, Palette.accent.opacity(0.7)], startPoint: .leading, endPoint: .trailing)) + Text("."))
                        .font(.system(size: 30, weight: .semibold))
                    Text("Bitlathe works out what it is and what you usually do with it.")
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                BoxPrompt(action: focus)
                if let report = app.detectionReport, let best = report.best, let text = app.detectedText {
                    Button { model.paste(text) } label: {
                        HStack(spacing: Space.sm) {
                            Image(systemName: "doc.on.clipboard").foregroundStyle(Palette.accent)
                            Text("On your clipboard: **\(best.score.reason)**")
                            Spacer()
                            Text("Paste ⌘V").font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, Space.md).padding(.vertical, Space.sm + 2)
                        .background(Palette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.medium, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("Put the clipboard in the box")
                }
                if !model.recent.isEmpty {
                    section("Pick up where you left off") {
                        VStack(spacing: 0) {
                            ForEach(Array(model.recent.enumerated()), id: \.element.id) { i, entry in
                                if i > 0 { Divider() }
                                RecentRow(entry: entry) { model.paste(entry.input) }
                            }
                        }
                        .background(Palette.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: Radius.medium, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Radius.medium, style: .continuous).strokeBorder(Palette.separator.opacity(0.6)))
                    }
                }
                if !model.usual.isEmpty {
                    (Text("Your usual: ") + Text(model.usual.joined(separator: "   ·   ")).foregroundStyle(.secondary))
                        .font(.caption).foregroundStyle(Palette.subtle)
                        .multilineTextAlignment(.center)
                }
                section("Try some data") {
                    FlowLayout(spacing: Space.sm, rowSpacing: Space.sm) {
                        ForEach(HomeSamples.all, id: \.label) { sample in
                            Chip(sample.label, symbol: sample.symbol) { model.paste(sample.text) }
                        }
                    }
                }
                section("Or say what you want") {
                    FlowLayout(spacing: Space.sm, rowSpacing: Space.sm) {
                        ForEach(HomeSamples.instructions, id: \.label) { sample in
                            InstructionChip(label: sample.label) { model.paste(sample.text) }
                        }
                    }
                }
            }
            .frame(maxWidth: SmartMetrics.emptyWidth)
            .padding(.horizontal, Space.xxl).padding(.vertical, Space.xl)
            // A little above centre reads as centred once the title bar is counted.
            .padding(.bottom, max(0, minHeight * 0.06))
            .frame(maxWidth: .infinity, minHeight: max(minHeight, 0))
        }
        .scrollBounceBehavior(.basedOnSize)
        // Clicks between the controls go through to the editor underneath, so you can just start typing.
        .background(Palette.editorBackground.allowsHitTesting(false))
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: Space.sm) {
            Text(title.uppercased()).font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(Palette.subtle)
            content()
        }
    }
}

/// The box, drawn: on an empty screen the editor underneath has no edges, so this shows where typing goes.
private struct BoxPrompt: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.sm) {
                RoundedRectangle(cornerRadius: 1).fill(Palette.accent).frame(width: 2, height: 20)
                Text("Paste or type here").foregroundStyle(Palette.subtle)
                Spacer()
                KeyHint("⌘V", "paste")
                KeyHint("⌘K", "all tools")
            }
            .font(.title3)
            .padding(.horizontal, Space.lg)
            .frame(height: 52)
            .background(Palette.raised.opacity(hovering ? 1 : 0.6), in: RoundedRectangle(cornerRadius: Radius.large, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.large, style: .continuous).strokeBorder(Palette.accent.opacity(0.45), lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("Smart Box. Paste or type anything.")
    }
}

private struct KeyHint: View {
    let keys: String
    let label: String
    init(_ keys: String, _ label: String) { self.keys = keys; self.label = label }
    var body: some View {
        HStack(spacing: Space.xs) {
            Text(keys).font(.caption.monospaced().weight(.medium))
                .padding(.horizontal, 5).padding(.vertical, 2)
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Palette.separator))
            Text(label).font(.caption)
        }
        .foregroundStyle(.secondary)
    }
}

/// A typed instruction shown as it would be typed (monospaced, neutral), unlike the data samples.
private struct InstructionChip: View {
    let label: String
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            Text(label).font(Typography.captionMono)
                .padding(.horizontal, Space.md).padding(.vertical, Space.xs + 1)
                .background(hovering ? Palette.raised : Palette.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.small, style: .continuous).strokeBorder(Palette.separator.opacity(0.6)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Type this in the box")
    }
}

private struct RecentRow: View {
    let entry: HistoryEntry
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.md) {
                Text(ToolRegistry.shared.tool(entry.toolID)?.name ?? entry.toolID)
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .frame(width: 120, alignment: .leading).lineLimit(1)
                Text(entry.input.replacingOccurrences(of: "\n", with: " "))
                    .font(Typography.captionMono).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: Space.md)
                Text(entry.createdAt, format: .relative(presentation: .named)).font(.caption).foregroundStyle(Palette.subtle)
            }
            .padding(.horizontal, Space.md).padding(.vertical, Space.sm + 1)
            .background(hovering ? Palette.raised : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Put this back in the box")
    }
}

/// Starters for the empty screen: one of each kind of data the box recognises.
enum HomeSamples {
    struct Sample { let label: String; let symbol: String; let text: String }
    static let all: [Sample] = [
        Sample(label: "JSON", symbol: "curlybraces", text: #"{"name":"Bitlathe","version":"1.0","tags":["mac","dev"],"nested":{"ok":true,"count":null}}"#),
        Sample(label: "JWT", symbol: "key", text: "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkFkYSBMb3ZlbGFjZSIsImlhdCI6MTUxNjIzOTAyMn0.EmiBPa0Exs9C9dSEpZD-MLrW0VjujRmRHL7LpzW1C4s"),
        Sample(label: "Timestamp", symbol: "clock", text: "1700000000"),
        Sample(label: "URL", symbol: "link", text: "https://shop.example.com/products/42?color=blue&utm_source=newsletter&utm_campaign=autumn"),
        Sample(label: "Base64", symbol: "textformat.abc", text: "eyJ1c2VyIjp7ImlkIjo0MiwibmFtZSI6IkFkYSJ9LCJhY3RpdmUiOnRydWV9"),
        Sample(label: "Cron", symbol: "calendar.badge.clock", text: "*/15 9-17 * * 1-5"),
        Sample(label: "Colour", symbol: "paintpalette", text: "#3D7BFF"),
        Sample(label: "curl", symbol: "terminal", text: #"curl -X POST https://api.example.com/v1/items -H 'Content-Type: application/json' -d '{"name":"widget","qty":2}'"#),
    ]
    /// Typed commands and instructions: say what you want, then the data.
    static let instructions: [Sample] = [
        Sample(label: "3 uuid v7", symbol: "", text: "3 uuid v7"),
        Sample(label: "sha256 hello", symbol: "", text: "sha256 hello"),
        Sample(label: "to yaml {…}", symbol: "", text: #"to yaml {"name":"Bitlathe","tags":["mac","dev"],"port":8080}"#),
        Sample(label: "base64 decode …", symbol: "", text: "base64 decode SGVsbG8sIEJpdGxhdGhlIQ=="),
        Sample(label: "snake_case …", symbol: "", text: "snake_case helloBraveNewWorld"),
        Sample(label: "password 24", symbol: "", text: "password 24"),
        Sample(label: "now", symbol: "", text: "now"),
    ]
}

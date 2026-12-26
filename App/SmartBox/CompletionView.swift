import SwiftUI
import BitlatheCore
import BitlatheUI

/// Between the first key and the answer: the field, and under it whatever helps to get to the end. Never a claim about
/// the text, and never red.
struct WaitingView: View {
    let model: SmartBoxModel
    let available: CGSize

    var body: some View {
        let width = AnswerColumn.width(model: model, available: available.width)
        VStack(spacing: 0) {
            SourceSlot(model: model, available: available)
            if let closing = model.stillToClose {
                // Where the answer's title will be, so finishing the document only changes the words.
                HStack(alignment: .firstTextBaseline, spacing: Space.md) {
                    Text(model.text.drop(while: \.isWhitespace).first == "<" ? "Unfinished markup" : "Unfinished JSON")
                        .font(Typography.title).foregroundStyle(Palette.subtle)
                        .accessibilityAddTraits(.isHeader)
                    HStack(spacing: Space.xs + Space.xxs) {
                        Text("Still to close:")
                        Text(closing).font(Typography.captionMono).lineLimit(1).truncationMode(.tail)
                    }
                    .font(.callout).foregroundStyle(Palette.subtle)
                    Spacer(minLength: 0)
                }
                .frame(width: width, height: SmartMetrics.headerHeight)
                .padding(.top, Space.sm)
            } else {
                WorkingNote(size: SourceToggle.size(of: model.text)).frame(width: width, height: SmartMetrics.headerHeight, alignment: .leading).padding(.top, Space.sm)
            }
            Spacer(minLength: 0)
        }
    }
}

/// Said only of a text that is so long that the page would stand empty for a while.
private struct WorkingNote: View {
    let size: String
    @State private var isShown = false

    var body: some View {
        HStack(spacing: Space.sm) {
            ProgressView().controlSize(.small)
            Text("Reading \(size)…").font(.callout).foregroundStyle(Palette.subtle)
        }
        .opacity(isShown ? 1 : 0)
        .accessibilityElement(children: .combine)
        .task {
            try? await Task.sleep(for: ToolSession.progressDelay)
            withAnimation(Motion.animation(Motion.fast)) { isShown = true }
        }
    }
}

/// Ways to finish a half-typed request. The keyboard stays in the field: ↓ and Return, or Tab for the first.
struct CompletionView: View {
    let model: SmartBoxModel
    let available: CGSize

    var body: some View {
        let width = AnswerColumn.width(model: model, available: available.width)
        VStack(spacing: 0) {
            SourceSlot(model: model, available: available)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(model.completions.enumerated()), id: \.element.id) { i, completion in
                        CompletionRow(completion: completion, isPointedAt: i == model.completionAt, key: key(for: i)) { model.complete(i) }
                    }
                }
                .padding(.top, Space.md)
                .padding(.bottom, Space.lg)
                .frame(width: width)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            HStack(spacing: Space.lg) {
                KeyHint("Choose", keys: "↑↓")
                KeyHint("Complete", keys: "⇥")
                Button("Use it as plain text") { model.treatAsText() }
                    .buttonStyle(.plain).font(.callout).foregroundStyle(Palette.subtle)
                    .help("Count, change the case, hash and more")
                Spacer(minLength: 0)
                KeyHint("Every tool", keys: "⌘K")
                KeyHint("Clear", keys: "esc")
            }
            .frame(width: width, height: SmartMetrics.footerHeight)
        }
    }

    /// Said once, on the row it would take.
    private func key(for index: Int) -> String? {
        if let at = model.completionAt { return index == at ? "↩" : nil }
        return index == 0 ? "⇥" : nil
    }
}

private struct CompletionRow: View {
    let completion: SmartBox.Completion
    let isPointedAt: Bool
    let key: String?
    let choose: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: choose) {
            HStack(spacing: Space.md) {
                Image(systemName: completion.symbol)
                    .foregroundStyle(isPointedAt ? AnyShapeStyle(Palette.accent) : AnyShapeStyle(Palette.subtle))
                    .frame(width: SmartMetrics.iconButton)
                // What is there already steps back, so the eye lands on what would be added.
                (Text(completion.text.prefix(completion.typed)).foregroundStyle(Palette.subtle) + Text(completion.text.dropFirst(completion.typed)))
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer(minLength: Space.md)
                Text(completion.gives).font(.callout).foregroundStyle(Palette.subtle).lineLimit(1)
                Keycap(key ?? "⇥").opacity(key == nil ? 0 : 1)
            }
            .padding(.horizontal, Space.sm)
            .frame(height: SmartMetrics.completionHeight)
            .background(isPointedAt ? Palette.accent.opacity(0.1) : hovering ? Palette.raised : .clear,
                        in: RoundedRectangle(cornerRadius: Radius.medium, style: .continuous))
            .contrastEdge(Radius.medium, if: isPointedAt)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, -Space.sm)
        .onHover { hovering = $0 }
        .accessibilityLabel("\(completion.text), gives \(completion.gives)")
        .accessibilityAddTraits(isPointedAt ? .isSelected : [])
    }
}

/// What a key does, for the foot of a screen: first what, then the key, as on every button.
struct KeyHint: View {
    let label: String
    let keys: String
    init(_ label: String, keys: String) { self.label = label; self.keys = keys }
    var body: some View {
        HStack(spacing: Space.xs + Space.xxs) {
            Text(label).foregroundStyle(Palette.subtle)
            Keycap(keys)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}

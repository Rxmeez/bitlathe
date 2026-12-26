import SwiftUI
import AppKit
import BitlatheCore
import BitlatheUI

/// Where the original of a document goes that is formatted in place: the body of the answer.
struct DocumentFrameKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

/// Where the box's field stands. Worked out rather than measured on the screen that shows it: screens come and go, and
/// the field is on its way from one to the next.
@MainActor
enum FieldPlace {
    /// The field on the home page sits in the upper part of the window, where the eye lands.
    private static let homeFraction: CGFloat = 0.22
    /// The line over it, "Paste anything, or just ask".
    static let headlineHeight: CGFloat = 40

    /// What stands after the text of an answer: Clear, and before it the way to open a long one.
    static let endWidth = Layout.iconButton + Space.sm

    static func headlineTop(_ window: CGSize) -> CGFloat { max((window.height * homeFraction).rounded(), Space.xxl) }

    static func home(_ window: CGSize) -> CGRect {
        let width = PageColumn.width(available: window.width, isWide: false)
        return CGRect(x: (window.width - width) / 2, y: headlineTop(window) + headlineHeight + Space.xl, width: width, height: SmartMetrics.fieldHeight)
    }

    /// Over an answer.
    static func top(_ model: SmartBoxModel, _ window: CGSize) -> CGRect {
        let width = AnswerColumn.width(model: model, available: window.width)
        let layout = SourceLayout(model: model)
        let text = layout.height(of: model.text, width: width - endWidth, limit: window.height * SmartMetrics.maxSourceShare)
        return CGRect(x: (window.width - width) / 2, y: Space.md, width: width, height: max(SmartMetrics.fieldHeight, text + Space.xs * 2))
    }
}

/// The one field of the box, with the one editor in it, over whatever screen is showing. It starts in the middle of the
/// home page and slides to the top when there is something in it. As it is never taken down, the caret, the undo history
/// and the keys being typed survive the way.
struct TravellingField: View {
    @Bindable var model: SmartBoxModel
    let controller: EditorController
    let window: CGSize
    /// The body of a document that is formatted in place, which is then where the text is.
    let document: CGRect?
    let paste: () -> Void

    /// The screen before this one. It differs only while the change to this one is being drawn.
    @State private var previous = SmartBoxModel.Screen.home
    /// Where the field was last seen. It goes from there when a document takes its place, and does not fly about unseen.
    @State private var restsAtHome = true
    @State private var wasDocument = false
    /// The screen has only just come up.
    @State private var arrives = false
    @State private var endWidth: CGFloat = 0
    @State private var examples: [HomeExample] = []
    @State private var hovering = false

    private struct Stage: Equatable { let screen: SmartBoxModel.Screen, isOpen: Bool, width: CGFloat }

    var body: some View {
        let layout = SourceLayout(model: model)
        let isHome = model.screen == .home
        let isDocument = layout.isDocument
        let field = isHome || isDocument && restsAtHome ? FieldPlace.home(window) : isDocument ? CGRect(x: 0, y: 0, width: 1, height: 1) : FieldPlace.top(model, window)
        let isLong = !layout.isOneLine && !isHome && !isDocument
        let isChanging = previous != model.screen
        // In the body of an answer the text comes with that answer, when what was there before has gone. So does the caret
        // back at home: on its own it would stand in the middle of nothing.
        // A folded source with a secret in its first line shows that line with the secret hidden, not the text.
        let masked = layout.isFolded && !isHome && !isDocument ? layout.masked : nil
        let isTextShown = masked == nil && (isDocument ? document != nil && layout.isVisible && !isChanging : !(isChanging && wasDocument))
        ZStack(alignment: .topLeading) {
            shape.fill(Surface.plain.color)
                .overlay(Color.clear.fieldSurface(line: !isHome))
                // Only what is said here moves at a pace of its own: where these stand, they share with the field.
                .overlay(shape.strokeBorder(Palette.accent.opacity(hovering ? 0.8 : 0.55), lineWidth: Layout.focusRing)
                    .animation(isHome ? Motion.arrive : Motion.animation(Motion.leave)) { $0.opacity(isHome ? 1 : 0) })
                .contrastEdge(Radius.large)
                .contentShape(shape)
                .onTapGesture { controller.focus() }
                .animation(isDocument ? Motion.animation(Motion.leave) : Motion.arrive) { $0.opacity(isDocument ? 0 : 1) }
                .allowsHitTesting(!isDocument)
                .placed(field)
            editor(layout, in: isDocument ? document ?? field : textPlace(layout, in: field, isLong: isLong))
                // ⌘E swaps the original and the formatted text, which lie on top of each other, at once.
                .animation(arrives && isTextShown ? Motion.arrive : nil) { $0.opacity(isTextShown ? 1 : 0) }
                .allowsHitTesting(isTextShown)
                .accessibilityHidden(!isTextShown)
            if let masked {
                Text(masked).font(Font(layout.config.font as CTFont)).lineLimit(1)
                    .padding(.leading, layout.config.horizontalInset + 5)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { model.editSource() }
                    .accessibilityLabel("Source, with its secrets hidden")
                    .placed(textPlace(layout, in: field, isLong: isLong))
            }
            placeholder(layout).placed(field)
            if !isHome, !isDocument, !model.text.isEmpty {
                HStack(spacing: Space.xs) {
                    if isLong {
                        SourceToggle(size: SourceToggle.size(of: model.text), isOpen: model.isEditingSource) { model.toggleSource() }
                            .tabStop("source", order: 1, label: "Source")
                    }
                    QuietIconButton("Clear", symbol: "xmark", help: "Clear (esc)") { model.clear() }.imageScale(.small)
                }
                    .onGeometryChange(for: CGFloat.self, of: \.size.width) { endWidth = $0 }
                    .padding(.trailing, Space.sm)
                    .padding(.vertical, Space.sm)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isLong && model.isEditingSource ? .topTrailing : .trailing)
                    .placed(field)
                    .transition(Motion.swap())
            }
        }
        .frame(width: window.width, height: window.height, alignment: .topLeading)
        .animation(isDocument || wasDocument ? nil : Motion.animation(isChanging ? Motion.travel : Motion.normal),
                   value: Stage(screen: model.screen, isOpen: model.isEditingSource && isLong, width: isHome ? 0 : field.width - window.width))
        .onChange(of: model.screen, initial: true) { settle() }
        .onChange(of: isDocument) { settle() }
        .task { examples = HomeExample.understood() }
        .task(id: arrives) {
            guard arrives else { return }
            try? await Task.sleep(for: .seconds(Motion.leave + Motion.fast))
            arrives = false
        }
    }

    private func settle() {
        if previous != model.screen { arrives = true }
        previous = model.screen
        wasDocument = SourceLayout(model: model).isDocument
        if !wasDocument { restsAtHome = model.screen == .home }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Radius.large, style: .continuous) }

    /// The text stands in the middle of the field, with the way to open it at its end.
    private func textPlace(_ layout: SourceLayout, in field: CGRect, isLong: Bool) -> CGRect {
        let width = field.width - (isLong ? endWidth + Space.sm * 2 : model.screen == .home ? 0 : FieldPlace.endWidth)
        let height = layout.height(of: model.text, width: width, limit: window.height * SmartMetrics.maxSourceShare)
        // Of a folded text only the first line shows, and nothing under it.
        let room = field.height - (layout.isFolded ? Space.sm : 0)
        return CGRect(x: field.minX, y: field.minY + (room - height) / 2, width: width, height: height)
    }

    private func editor(_ layout: SourceLayout, in place: CGRect) -> some View {
        CodeEditor(text: $model.text, language: layout.isDocument ? model.inputLanguage : .plain, placeholder: "",
                   error: layout.isDocument ? model.mistake : nil, annotations: marks, config: layout.config, controller: controller)
            .accessibilityLabel("Smart Box text")
            .placed(place)
    }

    /// Where a repair changed the text.
    private var marks: [Annotation] {
        guard model.showsText, !model.isEditedInPlace, model.mistake == nil, let session = model.shown?.session, session.inputText == model.text else { return [] }
        return session.output?.annotations.filter { $0.target == .input } ?? []
    }

    /// An example, set as what is typed will be and where the first letter goes. It is gone with the first key.
    private func placeholder(_ layout: SourceLayout) -> some View {
        let isEmpty = model.text.isEmpty
        return HStack(spacing: Space.md) {
            HomePlaceholder(examples: examples, font: Font(layout.config.font), isRunning: isEmpty)
                .frame(maxWidth: .infinity, alignment: .leading)
                .allowsHitTesting(false)
            Button(action: paste) {
                HStack(spacing: Space.xs + Space.xxs) {
                    Text("Paste").font(.callout).foregroundStyle(Palette.subtle)
                    ShellKeyCap("⌘V")
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Paste the clipboard (⌘V)")
            .accessibilityLabel("Paste the clipboard")
        }
        .padding(.leading, layout.config.horizontalInset + 5)       // the text view keeps 5 points of its own
        .padding(.trailing, Space.lg)
        .frame(maxHeight: .infinity)
        .onHover { hovering = $0 }
        .animation(isEmpty ? Motion.arrive : nil) { $0.opacity(isEmpty ? 1 : 0) }
        .allowsHitTesting(isEmpty)
        .accessibilityHidden(!isEmpty)
    }
}

private extension View {
    func placed(_ rect: CGRect) -> some View {
        frame(width: max(rect.width, 1), height: max(rect.height, 1)).offset(x: rect.minX, y: rect.minY)
    }
}

/// Teaches what can be said, one example at a time. With Reduce Motion it stays on the first.
private struct HomePlaceholder: View {
    let examples: [HomeExample]
    let font: Font
    let isRunning: Bool
    @State private var index = 0
    private static let exampleTime: Duration = .milliseconds(3600)

    var body: some View {
        ZStack(alignment: .leading) {
            if examples.indices.contains(index) {
                Text("Try “\(examples[index].phrase)”").id(index).transition(Motion.swap())
            }
        }
        .font(font)
        .foregroundStyle(Palette.subtle)
        .lineLimit(1)
        .accessibilityHidden(true)
        .task(id: isRunning && !examples.isEmpty) {
            index = 0
            while isRunning, !Task.isCancelled, examples.count > 1 {
                try? await Task.sleep(for: Self.exampleTime)
                guard !Task.isCancelled, let animation = Motion.animation(Motion.leave) else { return }
                withAnimation(animation) { index = (index + 1) % examples.count }
            }
        }
    }
}

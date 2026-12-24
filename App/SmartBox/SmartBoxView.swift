import SwiftUI
import BitlatheCore
import BitlatheUI

/// Where the source text is drawn. Whichever screen is up publishes the frame it keeps free for the text, and the one
/// editor moves there. To let the home screen place it too, make this a typealias of its key.
struct SourceFrameKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

/// Bitlathe's home: one box. Paste or type anything; it is recognised and the answer takes the screen, with the
/// source small above it. When it is not recognised the screen asks, rather than guessing.
struct SmartBoxView: View {
    @Bindable var model: SmartBoxModel
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var scheme
    @State private var editor = EditorController()
    @State private var source = SourceTextView()

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                switch model.screen {
                case .home:
                    HomeEmptyState(model: model, minHeight: geo.size.height) { editor.focus() }
                        .transition(.opacity)
                case .waiting:
                    SourceSlot(model: model, available: geo.size)
                        .frame(maxHeight: .infinity, alignment: .top)
                case .unsure:
                    UnsureView(model: model, available: geo.size).transition(.opacity)
                case .answer:
                    AnswerView(model: model, available: geo.size) { jumpToError() }.transition(.opacity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            // One editor for the whole life of the screen, over whatever is showing: the caret, the undo history and
            // the keys being typed all survive the move from the middle of the window to the top.
            .overlayPreferenceValue(SourceFrameKey.self) { anchor in
                GeometryReader { proxy in
                    SourceEditor(model: model, controller: editor, frame: anchor.map { proxy[$0] }, window: proxy.size)
                }
            }
            .animation(Motion.animation(Motion.normal), value: model.screen)
            .animation(Motion.animation(Motion.normal), value: model.isEditingSource)
        }
        .background(surface)
        .background(SmartBoxEvents(handler: SmartBoxKeys(model: model, app: app, editor: editor), source: source))
        .focusedSceneValue(\.toolSession, model.resultSession)
        .focusedSceneValue(\.smartBox, model)
        .onAppear {
            model.replaceInEditor = { [editor] new in
                let length = (editor.string as NSString).length
                guard editor.replace(ranges: [NSRange(location: 0, length: length)], with: [new]) else { return false }
                editor.setSelectedRanges([NSRange(location: (new as NSString).length, length: 0)])
                return true
            }
            Task { await model.reloadMemory() }
            DispatchQueue.main.async { editor.focus() }
        }
        .onChange(of: SourceLayout(model: model).isFolded, initial: true) { _, folded in source.staysAtTop = folded }
        .onDisappear { model.replaceInEditor = nil }
        .onChange(of: model.isEmpty) { _, empty in if empty { editor.focus() } }
    }

    /// The editor theme's own background, so a formatted document sits on the window rather than in a box on it.
    private var surface: Color {
        let theme = EditorTheme.named(Settings.shared.editorTheme)
        return Color(nsColor: NSColor(hex: (scheme == .dark ? theme.dark : theme.light).background))
    }

    /// Puts the caret on the mistake.
    private func jumpToError() {
        guard let error = model.error else { return }
        model.editSource()
        let length = (model.text as NSString).length
        let at = error.range?.lowerBound ?? error.line.map { model.text.utf16Offset(line: $0, column: error.column ?? 1) } ?? 0
        editor.setSelectedRanges([NSRange(location: min(at, length), length: 0)])
        editor.focus()
    }
}

/// The editor, moved to the frame the screen keeps for it. Without a frame (a formatted document fills the window) it
/// stays put, unseen but still holding the keyboard, so typing goes on working.
private struct SourceEditor: View {
    @Bindable var model: SmartBoxModel
    let controller: EditorController
    let frame: CGRect?
    let window: CGSize

    var body: some View {
        let layout = SourceLayout(model: model)
        let visible = frame != nil && layout.isVisible
        let place = frame ?? CGRect(x: (window.width - SmartMetrics.emptyWidth) / 2, y: window.height * 0.4,
                                    width: SmartMetrics.emptyWidth, height: SmartMetrics.fieldHeight)
        CodeEditor(text: $model.text, language: layout.isDocument ? model.inputLanguage : .plain, placeholder: "",
                   error: layout.isDocument ? model.error : nil, config: layout.config, controller: controller)
            .accessibilityLabel("Smart Box text")
            .frame(width: max(place.width, 1), height: max(place.height, 1))
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(visible)
            .accessibilityHidden(!visible)
            .offset(x: place.minX, y: place.minY)
    }
}

import SwiftUI
import BitlatheCore
import BitlatheUI

/// The field drawn around that text. It is one shape, drawn behind every screen, so that it travels with the text.
struct SourceFieldKey: PreferenceKey {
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

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                switch model.screen {
                case .home:
                    HomeEmptyState(model: model, minHeight: geo.size.height) { editor.focus() }
                        // The travelling field starts from the home screen's own, wherever that is.
                        .backgroundPreferenceValue(HomeFieldFrameKey.self) { text in
                            GeometryReader { proxy in
                                if let text {
                                    let rect = SourceLayout(model: model).frame(aroundText: proxy[text])
                                    Color.clear.frame(width: rect.width, height: rect.height)
                                        .anchorPreference(key: SourceFieldKey.self, value: .bounds) { $0 }
                                        .offset(x: rect.minX, y: rect.minY)
                                }
                            }
                        }
                        .transition(.opacity)
                case .waiting:
                    WaitingView(model: model, available: geo.size)
                case .completing:
                    CompletionView(model: model, available: geo.size).transition(.opacity)
                case .unsure:
                    UnsureView(model: model, available: geo.size).transition(.opacity)
                case .answer:
                    AnswerView(model: model, available: geo.size) { jumpToError() }.transition(.opacity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            .backgroundPreferenceValue(SourceFieldKey.self) { field in
                GeometryReader { proxy in
                    // At home the field is drawn by the home screen; this one waits in the same place, unseen.
                    let rect = field.map { proxy[$0] } ?? .zero
                    RoundedRectangle(cornerRadius: Radius.large, style: .continuous).fill(Palette.raised)
                        .contrastEdge(Radius.large)
                        .frame(width: rect.width, height: rect.height)
                        .opacity(field == nil || model.screen == .home ? 0 : 1)
                        .offset(x: rect.minX, y: rect.minY)
                }
            }
            // One editor for the whole life of the screen, over whatever is showing: the caret, the undo history and
            // the keys being typed all survive the move from the middle of the window to the top.
            .overlayPreferenceValue(HomeFieldFrameKey.self) { anchor in
                GeometryReader { proxy in
                    SourceEditor(model: model, controller: editor, frame: anchor.map { proxy[$0] }, window: proxy.size)
                }
            }
            .animation(Motion.animation(Motion.normal), value: model.screen)
            // The original and the formatted text lie on top of each other: swapped, not blended.
            .animation(model.showsInPlace ? nil : Motion.animation(Motion.normal), value: model.isEditingSource)
        }
        .environment(\.tabStops, model.tabStops)
        .background(surface)
        .background(SpokenAnswer(model: model))
        .background(SmartBoxEvents(handler: SmartBoxKeys(model: model, app: app, editor: editor)))
        .focusedSceneValue(\.toolSession, model.resultSession)
        .focusedSceneValue(\.smartBox, model)
        .onAppear {
            model.editorOnScreen = editor
            model.isUndoing = { [editor] in editor.isUndoing }
            model.replaceInEditor = { [editor] new in
                let length = (editor.string as NSString).length
                guard editor.replace(ranges: [NSRange(location: 0, length: length)], with: [new]) else { return false }
                editor.setSelectedRanges([NSRange(location: (new as NSString).length, length: 0)])
                return true
            }
            Task { await model.reloadMemory() }
            DispatchQueue.main.async { editor.focus() }
        }
        // Going away and straight back, the old screen is gone only after the new one has arrived.
        .onDisappear {
            model.tabStops.drop()
            guard model.editorOnScreen === editor else { return }
            model.replaceInEditor = nil; model.isUndoing = nil
        }
        .onChange(of: model.isEmpty) { _, empty in if empty { editor.focus() } else { app.emptied = nil } }
    }

    /// The editor theme's own background, so a formatted document sits on the window rather than in a box on it.
    private var surface: Color {
        let theme = EditorTheme.named(Settings.shared.editorTheme)
        return Color(nsColor: NSColor(hex: (scheme == .dark ? theme.dark : theme.light).background))
    }

    /// Puts the caret on the mistake.
    private func jumpToError() {
        guard let error = model.shown?.error else { return }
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

    /// Where a repair changed the text.
    private var marks: [Annotation] {
        guard model.showsText, !model.isEditedInPlace, model.mistake == nil, let session = model.shown?.session, session.inputText == model.text else { return [] }
        return session.output?.annotations.filter { $0.target == .input } ?? []
    }

    var body: some View {
        let layout = SourceLayout(model: model)
        let visible = frame != nil && layout.isVisible
        // The home screen says where the first letter goes; the editor keeps some room of its own around the text.
        let place = frame.map { model.screen == .home ? layout.frame(aroundText: $0) : $0 } 
            ?? CGRect(x: 0, y: 0, width: window.width, height: SmartMetrics.fieldHeight)
        CodeEditor(text: $model.text, language: layout.isDocument ? model.inputLanguage : .plain, placeholder: "",
                   error: layout.isDocument ? model.mistake : nil, annotations: marks, config: layout.config, controller: controller)
            .accessibilityLabel("Smart Box text")
            .frame(width: max(place.width, 1), height: max(place.height, 1))
            .opacity(visible ? 1 : 0)
            .animation(nil, value: visible)
            .allowsHitTesting(visible)
            .accessibilityHidden(!visible)
            .offset(x: place.minX, y: place.minY)
    }
}

import SwiftUI
import BitlatheCore
import BitlatheUI

/// Bitlathe's home: one box. Paste or type anything; it is recognised and the answer takes the screen, with the
/// source small above it. When it is not recognised the screen asks, rather than guessing.
struct SmartBoxView: View {
    @Bindable var model: SmartBoxModel
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var scheme
    @State private var editor = EditorController()
    /// The screen being left has nothing on it but the field, so there is nothing to wait for, once the field is out of the way.
    @State private var isWaiting = false
    @State private var leftHome = ContinuousClock.now

    var body: some View {
        GeometryReader { geo in
            // What there was goes, and then what comes takes its place: two screens are never on top of each other.
            let swap = Motion.swap(after: isWaiting && model.screen != .home ? fieldIsPassing : Motion.leave)
            ZStack(alignment: .top) {
                switch model.screen {
                case .home: HomeEmptyState(model: model, window: geo.size) { editor.focus() }
                    // The field passes the headline on its way down.
                    .transition(Motion.swap(after: Motion.travel / 2))
                case .waiting: WaitingView(model: model, available: geo.size).transition(swap)
                case .completing: CompletionView(model: model, available: geo.size).transition(swap)
                case .unsure: UnsureView(model: model, available: geo.size).transition(swap)
                case .answer: AnswerView(model: model, available: geo.size) { jumpToError() }.transition(swap)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            // The original and the formatted text lie on top of each other: swapped, not blended.
            .animation(model.showsInPlace ? nil : Motion.animation(Motion.normal), value: model.isEditingSource)
            .animation(Motion.animation(Motion.leave), value: model.screen)
            .overlayPreferenceValue(DocumentFrameKey.self) { anchor in
                GeometryReader { proxy in
                    TravellingField(model: model, controller: editor, window: proxy.size, document: anchor.map { proxy[$0] }) { app.openClipboardInBox() }
                }
            }
            .onChange(of: model.screen, initial: true) { old, _ in
                if old == .home { leftHome = .now }
                isWaiting = model.screen == .waiting && model.stillToClose == nil
            }
        }
        .background(surface)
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
            guard model.editorOnScreen === editor else { return }
            model.replaceInEditor = nil; model.isUndoing = nil
        }
        .onChange(of: model.isEmpty) { _, empty in if empty { editor.focus() } else { app.emptied = nil } }
    }

    /// How long until the field, on its way up, has cleared the first line of what comes under it.
    private var fieldIsPassing: Double {
        let gone = leftHome.duration(to: .now) / .seconds(1)
        return max(0, Motion.travel * 0.7 - gone)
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

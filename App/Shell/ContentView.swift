import SwiftUI
import BitlatheCore
import BitlatheUI
import BitlatheTools

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openSettings) private var openSettings
    // smartbox: the window opens on the Smart Box with the tool list tucked away (the sidebar button brings it back).
    @State private var columnVisibility: NavigationSplitViewVisibility = .detailOnly
    @State private var onboarding = OnboardingController.shared // onboarding

    var body: some View {
        @Bindable var model = model
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: Layout.sidebarMin, ideal: Layout.sidebarIdeal, max: Layout.sidebarMax)
        } detail: {
            detail.themedText()
        }
        .navigationTitle(model.isHome ? AppFlavour.displayName : model.placeName)
        .modifier(HideToolbarTitle())
        .toolbar { toolbar }
        .background(escape)
        .focusedSceneValue(\.appModel, model)
        .overlay { CommandPaletteOverlay().themedText() }
        // onboarding: welcome sheet (first launch, or Help > Show Welcome)
        .sheet(isPresented: Binding { onboarding.isPresented(in: model) } set: { if !$0 { onboarding.isPresented = false } }) {
            OnboardingView { onboarding.finish(); model.focusEditor() }.interactiveDismissDisabled()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.detectClipboardIfNeeded()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in model.forgetOwnCopy() }
        .onChange(of: model.selectedToolID) {
            // Walking down the sidebar with the arrow keys keeps the keyboard there; every other way in is to type.
            if NSApp.keyWindow?.firstResponder is NSTableView, NSApp.currentEvent?.type == .keyDown { return }
            model.focusEditor()
        }
        .onAppear {
            onboarding.presentIfFirstLaunch(in: model) // onboarding
            model.detectClipboardIfNeeded()
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "BLSettings") { openSettings() }
            #endif
        }
        // On closing rather than on opening, so a link or the Quick Panel can open the window straight on a tool.
        .onDisappear { if onboarding.isPresented(in: model) { onboarding.isPresented = false }; model.left() }
        .background(WindowReader { model.entered($0) })
    }

    // MARK: Toolbar

    /// Always the same items in the same places: where you are on the left, everything else on the right.
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { model.goBack() } label: { Label("Back", systemImage: "chevron.left") }
                .help("Back (⌘[)").disabled(!model.canGoBack)
            Button { model.goForward() } label: { Label("Forward", systemImage: "chevron.right") }
                .help("Forward (⌘])").disabled(!model.canGoForward)
        }
        ToolbarItem(placement: .navigation) { PlaceTitle() }
        ToolbarItem(placement: .automatic) { Spacer() }
        ToolbarItem(placement: .automatic) {
            if model.inspectable {
                Button { model.toggleInspector() } label: { Label("Details", systemImage: "sidebar.trailing") }
                    .help(model.inspectorIsShown ? "Hide options and history (⌥⌘I)" : "Show options and history (⌥⌘I)")
            }
        }
        ToolbarItem(placement: .automatic) { SearchButton { model.togglePalette() } }
    }

    /// Esc goes back from any screen but home, where it belongs to the box.
    private var escape: some View {
        Button("Go back") { model.stepBack() }
            .keyboardShortcut(.cancelAction)
            .disabled(model.isHome || model.showPalette || onboarding.isPresented(in: model))
            .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
    }

    // MARK: Screens

    private var detail: some View {
        ZStack {
            screen
                .id(model.selectedToolID)
                .transition(model.sharedAnswer == nil ? Motion.swap() : .identity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Surface.plain.color)
        .onGeometryChange(for: Bool.self) { $0.size.width >= Layout.inspectorIdeal + Layout.workMin } action: { model.hasRoomForInspector = $0 }
        .onChange(of: model.sidebarGivesWay) { withAnimation(Motion.animation(Motion.normal)) { columnVisibility = .detailOnly } }
        .animation(model.sharedAnswer == nil ? Motion.animation(Motion.leave) : nil, value: model.selectedToolID)
    }

    @ViewBuilder
    private var screen: some View {
        @Bindable var model = model
        if model.isHome {
            SmartBoxView(model: model.smartBox) // smartbox: home
        } else if model.selectedToolID == ClipboardMonitor.sidebarID, model.settings.clipboardHistoryEnabled {
            ClipboardView() // clipboard: opt-in history destination
        } else if let tool = model.selectedTool, tool.kind == .pipeline, let editor = model.pipelines.editor(forToolID: tool.id) { // pipelines:
            PipelineEditorView(editor: editor)
        } else if let session = model.currentSession {
            ToolScreen(session: session)
                .environment(\.optionsInInspector, model.inspectorIsShown && model.inspectorTab == 0)
                .environment(\.bringsInOptions, model.sharedAnswer === session)
                .overlay(alignment: .bottom) { ClipboardSuggestion(session: session) }
                .modifier(EmptyMeansHome(session: session))
                // Part of the screen, so it fades in and out with it. Shared by all of them, it would slide in and out
                // between home and a tool, and drag the arriving screen sideways.
                .inspector(isPresented: Binding { model.inspectorIsShown } set: { if model.hasRoomForInspector { model.showInspector = $0 } }) {
                    InspectorView(session: session, tab: $model.inspectorTab)
                        .inspectorColumnWidth(min: Layout.inspectorMin, ideal: Layout.inspectorIdeal, max: Layout.inspectorMax)
                }
        } else {
            ContentUnavailableView {
                Label("This tool is no longer here", systemImage: "wrench.and.screwdriver")
            } actions: {
                Button("Go home") { model.goHome() }
            }
        }
    }
}

extension AppModel {
    /// Name of the screen in front, for the title and the menus.
    var placeName: String {
        if isHome { return "Home" }
        if selectedToolID == ClipboardMonitor.sidebarID { return "Clipboard" }
        return selectedTool?.name ?? AppFlavour.displayName
    }

    /// Screens the options and history column belongs to: tools, not home, the clipboard list or the pipeline editor.
    var inspectable: Bool { !isHome && selectedTool.map { $0.kind != .pipeline } ?? false }
}

/// "Home › JSON Formatter": where you are, and the way home.
private struct PlaceTitle: View {
    @Environment(AppModel.self) private var model
    @State private var hovering = false
    /// Room for the longest name, always. An item that grows and shrinks with the name makes the toolbar lay itself out
    /// again in the middle of the change of screen: the arrows ran over the title, and "Home" came back further right.
    private static let width: CGFloat = 280

    var body: some View {
        HStack(spacing: Space.xs + Space.xxs) {
            Button { model.homeCommand() } label: {
                Text("Home")
                    .foregroundStyle(model.isHome || hovering ? Palette.text : Palette.secondary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help("Home (⇧⌘H)")
            if !model.isHome {
                Image(systemName: "chevron.compact.right").foregroundStyle(Palette.subtle).accessibilityHidden(true)
                Text(model.placeName).fontWeight(.semibold).lineLimit(1).truncationMode(.tail)
                    .accessibilityAddTraits(.isHeader)
            }
        }
        .font(.callout)
        .padding(.horizontal, Space.xs)
        .frame(width: Self.width, alignment: .leading)
    }
}

/// Looks like a search field and opens the palette: every tool, every action and any request are behind it.
private struct SearchButton: View {
    let action: () -> Void
    @State private var hovering = false
    private static let width: CGFloat = 220

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.sm) {
                Image(systemName: "magnifyingglass").imageScale(.small)
                // Not a Spacer: SwiftUI takes any toolbar item holding one for a flexible space, and drops the rest.
                Text("Search or ask").frame(maxWidth: .infinity, alignment: .leading)
                Text("⌘K").font(.caption.weight(.medium))
            }
            .font(.callout)
            .foregroundStyle(Palette.subtle)
            .padding(.horizontal, Space.sm)
            .frame(width: Self.width, height: Space.xl)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.small, style: .continuous).strokeBorder(Palette.separator.opacity(hovering ? 1 : 0)))
            .contrastEdge(Radius.small)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Find a tool or an action, or say what you want (⌘K)")
        .accessibilityLabel("Search or ask")
    }
}

/// When the person empties a tool there is nothing left to look at, so it goes home. Only on the change from something
/// to nothing: a tool that opens empty stays, and so does pasting over everything, which is never empty in between.
private struct EmptyMeansHome: ViewModifier {
    @Environment(AppModel.self) private var model
    let session: ToolSession

    func body(content: Content) -> some View {
        content.onChange(of: session.holdsWork) { had, has in
            guard had, !has, session.tool.io.input == .text else { return }
            Task {
                // A drop or an opened file clears the text a moment before it fills the screen again.
                try? await Task.sleep(for: .milliseconds(60))
                if !session.holdsWork { model.leaveEmptied(session) }
            }
        }
    }
}

/// The tool header already shows the name; keep the window title for Mission Control/Window menu but hide it in the toolbar.
struct HideToolbarTitle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.toolbar(removing: .title)
        } else {
            content
        }
    }
}

/// Over an empty tool, when something for a different tool was just copied: one line, one button, easily ignored.
private struct ClipboardSuggestion: View {
    @Environment(AppModel.self) private var model
    let session: ToolSession

    var body: some View {
        ZStack {
            if let offer = model.toolSuggestion, !session.holdsWork {
                HStack(spacing: Space.md) {
                    Label(offer.title, systemImage: offer.symbol).lineLimit(1)
                    Button("Open in \(offer.toolName)") { model.takeSuggestion() }.controlSize(.small)
                    Button { model.dismissSuggestion() } label: { Image(systemName: "xmark").imageScale(.small).foregroundStyle(Palette.subtle) }
                        .buttonStyle(.plain).help("Dismiss").accessibilityLabel("Dismiss suggestion")
                }
                .font(.callout)
                .padding(.leading, Space.lg).padding(.trailing, Space.md).padding(.vertical, Space.sm)
                .background(Palette.floating, in: Capsule())
                .overlay(Capsule().strokeBorder(Palette.separator))
                .shadow(color: Palette.shadow(0.12), radius: Space.sm, y: Space.xxs)
                .padding(.bottom, Layout.statusHeight + Space.lg)
                .transition(.opacity)
            }
        }
        .animation(Motion.animation(Motion.normal), value: model.toolSuggestion)
    }
}

struct InspectorView: View {
    @Bindable var session: ToolSession
    @Binding var tab: Int

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                Text("Options").tag(0)
                Text("History").tag(1)
                Text("About").tag(2)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(Space.md)
            Divider()
            switch tab {
            case 1:
                InspectorHistoryView(session: session)
            case 2:
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.md) {
                        Label(session.tool.name, systemImage: session.tool.symbol).font(Typography.headline)
                        Text(session.tool.summary).font(.callout)
                        Text("ID: \(session.tool.id)").font(Typography.captionMono).foregroundStyle(Palette.subtle)
                        Text("Category: \(session.tool.category.title)").font(.caption).foregroundStyle(Palette.subtle)
                        if !session.tool.keywords.isEmpty { Text("Keywords: " + session.tool.keywords.joined(separator: ", ")).font(.caption).foregroundStyle(Palette.subtle) }
                        Text("CLI: bl \(session.tool.id)").font(Typography.captionMono).foregroundStyle(Palette.subtle)
                        Text("URL: \(DeepLink.appScheme)://tool/\(session.tool.id)?input=…").font(Typography.captionMono).foregroundStyle(Palette.subtle)
                    }
                    .padding(Space.lg)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            default:
                if session.tool.optionFields.isEmpty {
                    Text("This tool has no options").foregroundStyle(Palette.subtle).padding().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    InspectorOptions(session: session)
                }
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.chrome)
    }
}

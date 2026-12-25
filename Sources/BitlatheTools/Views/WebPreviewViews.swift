import SwiftUI
import WebKit
import AppKit
import UniformTypeIdentifiers
import BitlatheCore
import BitlatheUI

// MARK: - Assets

/// Bundled JS/CSS read once and cached. Mermaid is ~3.5 MB, so it is loaded off the main thread.
enum WebPreviewAssets {
    struct Bundle: Sendable {
        var hljsJS: String?
        var hljsLight: String?
        var hljsDark: String?
        var mermaidJS: String?
    }

    private static func read(_ name: String) -> String? {
        JSBundles.resourceURL(name).flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }

    /// Lazily initialised exactly once (thread-safe static).
    static let shared: Bundle = Bundle(hljsJS: read("highlight.min.js"), hljsLight: read("hljs-github.min.css"),
                                       hljsDark: read("hljs-github-dark.min.css"), mermaidJS: read("mermaid.min.js"))

    static func load() async -> Bundle {
        await Task.detached(priority: .userInitiated) { shared }.value
    }
}

// MARK: - WebPreview

/// Offline, non-persistent WKWebView host. All network is blocked by a content rule list; links open in the
/// default browser only on an explicit user click.
struct WebPreview: NSViewRepresentable {
    var html: String
    var javascript: Bool
    /// "auto", "light" or "dark".
    var appearance: String
    var reloadToken: Int = 0
    /// Stays out of sight until the page is there, for a page without a card of its own: an empty web view is a white box.
    var waitsForPage = false

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = javascript
        let web = SearchableWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.allowsBackForwardNavigationGestures = false
        web.alphaValue = waitsForPage ? 0 : 1
        #if DEBUG
        // Scripted pictures are taken of windows that others cover, and WebKit does not draw those.
        if StorePaths.isHarnessLaunch, web.responds(to: NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")) {
            web.setValue(false, forKey: "windowOcclusionDetectionEnabled")
        }
        #endif
        context.coordinator.web = web
        context.coordinator.install(on: web)
        return web
    }

    func updateNSView(_ web: WKWebView, context: Context) {
        web.appearance = switch appearance {
        case "light": NSAppearance(named: .aqua)
        case "dark": NSAppearance(named: .darkAqua)
        default: nil
        }
        context.coordinator.update(html: html, javascript: javascript, token: reloadToken)
    }

    static func dismantleNSView(_ web: WKWebView, coordinator: Coordinator) {
        coordinator.cancel()
        web.navigationDelegate = nil
        web.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        weak var web: WKWebView?
        private var ready = false
        private var html = ""
        private var javascript = false
        private var token = 0
        private var loaded: (html: String, javascript: Bool, token: Int)?
        private var debounce: Task<Void, Never>?
        private var scrollY: Double = 0
        private var allowJS = false

        private static var ruleListTask: Task<WKContentRuleList?, Never>?

        /// Blocks every URL, then un-blocks about:/data:/blob: so the inline document itself still renders.
        private static func ruleList() -> Task<WKContentRuleList?, Never> {
            if let t = ruleListTask { return t }
            let json = """
            [{"trigger":{"url-filter":".*"},"action":{"type":"block"}},
             {"trigger":{"url-filter":"^about:"},"action":{"type":"ignore-previous-rules"}},
             {"trigger":{"url-filter":"^data:"},"action":{"type":"ignore-previous-rules"}},
             {"trigger":{"url-filter":"^blob:"},"action":{"type":"ignore-previous-rules"}}]
            """
            let t = Task { @MainActor in
                try? await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "bitlathe.block-all", encodedContentRuleList: json)
            }
            ruleListTask = t
            return t
        }

        func install(on web: WKWebView) {
            Task { @MainActor [weak self, weak web] in
                let list = await Self.ruleList().value
                guard let self, let web else { return }
                if let list { web.configuration.userContentController.add(list) }
                self.ready = true
                self.reload(now: true)
            }
        }

        func cancel() { debounce?.cancel() }

        func update(html: String, javascript: Bool, token: Int) {
            self.html = html
            self.javascript = javascript
            self.token = token
            guard ready else { return }
            if let l = loaded, l.html == html, l.javascript == javascript, l.token == token { return }
            let immediate = loaded == nil || loaded?.javascript != javascript || loaded?.token != token
            reload(now: immediate)
        }

        private func reload(now: Bool) {
            debounce?.cancel()
            debounce = Task { @MainActor [weak self] in
                if !now { try? await Task.sleep(for: .milliseconds(180)) }
                guard !Task.isCancelled, let self, let web = self.web else { return }
                if self.loaded != nil {
                    if let y = try? await web.evaluateJavaScript("window.scrollY") as? Double { self.scrollY = y }
                }
                guard !Task.isCancelled else { return }
                self.allowJS = self.javascript
                self.loaded = (self.html, self.javascript, self.token)
                web.loadHTMLString(self.html, baseURL: nil)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            webView.alphaValue = 1
            let y = scrollY
            guard y > 0 else { return }
            Task { @MainActor [weak webView] in
                _ = try? await webView?.evaluateJavaScript("window.scrollTo(0,\(y))")
                try? await Task.sleep(for: .milliseconds(350))
                _ = try? await webView?.evaluateJavaScript("window.scrollTo(0,\(y))")
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     preferences: WKWebpagePreferences) async -> (WKNavigationActionPolicy, WKWebpagePreferences) {
            preferences.allowsContentJavaScript = allowJS
            let url = navigationAction.request.url
            let scheme = url?.scheme?.lowercased()
            if navigationAction.navigationType == .linkActivated, let url {
                if scheme == "http" || scheme == "https" || scheme == "mailto" { NSWorkspace.shared.open(url) }
                else if scheme == "about", url.absoluteString.contains("#") { return (.allow, preferences) }
                return (.cancel, preferences)
            }
            if navigationAction.navigationType == .other || navigationAction.navigationType == .reload,
               scheme == nil || scheme == "about" || scheme == "data" {
                return (.allow, preferences)
            }
            return (.cancel, preferences)
        }
    }
}

// MARK: - Shared screen

/// The page, with what changes how it is shown beside its title.
private struct WebPreviewScreen<Badges: View, Menus: View>: View {
    @Bindable var session: ToolSession
    let title: String
    /// What is copied and saved.
    let document: String?
    /// The same page as it is drawn here, when that differs.
    var drawn: String?
    var isWide = true
    let javascript: Bool
    let appearance: String
    let exportName: String
    let hasBadges: Bool
    @ViewBuilder var badges: Badges
    @ViewBuilder var optionMenu: Menus

    @State private var reloadToken = 0

    var body: some View {
        ToolPage(session: session, style: style) { toolbar } result: { frame, _ in
            VStack(spacing: 0) {
                if let document {
                    WebPreview(html: drawn ?? document, javascript: javascript, appearance: appearance, reloadToken: reloadToken)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
                        .padding(.horizontal, Space.xl)
                }
                if hasBadges {
                    HStack(spacing: Space.lg) { badges; Spacer(minLength: 0) }
                        .font(.callout).lineLimit(1)
                        .padding(.horizontal, Space.xl)
                        .frame(height: Layout.optionBarHeight)
                } else { Color.clear.frame(height: Space.xl) }
            }
            .frame(maxWidth: isWide ? .infinity : frame.column + Space.xl * 2)
        }
    }

    private var style: ToolPageStyle {
        var s = ToolPageStyle()
        s.title = title
        s.copyTitle = "Copy HTML"
        s.copy = { if let document { Clipboard.copy(document, toast: nil) } }
        s.hidesOptions = true
        s.isWide = isWide
        return s
    }

    private var toolbar: some View {
        HStack(spacing: Space.sm) {
            Picker("Appearance", selection: Binding(get: { session.option("appearance").stringValue },
                                                    set: { session.setOption("appearance", .string($0)) })) {
                Image(systemName: "circle.lefthalf.filled").tag("auto").help("Match the system").accessibilityLabel("Match the system")
                Image(systemName: "sun.max").tag("light").help("Light").accessibilityLabel("Light")
                Image(systemName: "moon").tag("dark").help("Dark").accessibilityLabel("Dark")
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .help("Appearance of the preview")
            QuietMenu("Preview options", symbol: "slider.horizontal.3") {
                optionMenu
                Divider()
                Button("Reload", systemImage: "arrow.clockwise") { reloadToken += 1 }.disabled(document == nil)
                Button("Save as HTML…", systemImage: "square.and.arrow.down") {
                    if let document { FilePanels.save(Data(document.utf8), suggestedName: exportName, type: .html) }
                }.disabled(document == nil)
            }
        }
    }
}

// MARK: - HTML preview

private struct HTMLPreviewView: View {
    @Bindable var session: ToolSession

    var body: some View {
        let js = session.option("javascript").boolValue
        let external = session.output?.metadata.first { $0.label == "External resources" }
        let base = (session.inputFileName as NSString?)?.deletingPathExtension ?? "preview"
        WebPreviewScreen(session: session, title: "Page preview", document: session.output?.text, javascript: js,
                         appearance: session.option("appearance").stringValue,
                         exportName: base + ".html", hasBadges: js || external != nil) {
            if js { StatusBadge("JavaScript on", .warning).font(.callout).help("Scripts run in a sandboxed, offline web view") }
            if let external {
                Label("External resources blocked", systemImage: "network.slash")
                    .foregroundStyle(Palette.subtle)
                    .help(external.value)
            }
        } optionMenu: {
            Toggle("Allow JavaScript", isOn: Binding(get: { js }, set: { session.setOption("javascript", .bool($0)) }))
            Toggle("Wrap fragments in <html>", isOn: Binding(get: { session.option("wrapFragment").boolValue },
                                                            set: { session.setOption("wrapFragment", .bool($0)) }))
        }
    }
}

// MARK: - Markdown preview

extension MarkdownPreviewTool {
    /// The page without margins, on the screen's own background, so that it starts where the title above it does.
    @MainActor
    static func flush(_ page: String, dark: Bool) -> String {
        let background = String(format: "#%06X", Surface.plain.background(EditorTheme.named(Settings.shared.editorTheme), dark: dark))
        let style = "<style>html, body { background: \(background) !important; } body { max-width: none; margin: 0; padding: 0 0 \(Int(Space.xl))px; } body > :first-child { margin-top: 0; }</style>"
        return page.replacingOccurrences(of: "</head>", with: style + "</head>")
    }

    /// The whole page for some rendered Markdown, with only the scripts it needs: drawing diagrams takes megabytes.
    @MainActor
    static func page(html: String, session: ToolSession, assets: WebPreviewAssets.Bundle, dark: Bool) -> String {
        var o = Options()
        o.mermaid = session.option("mermaid").boolValue && html.contains("language-mermaid")
        o.highlight = session.option("highlight").boolValue && html.contains("<pre")
        o.appearance = session.option("appearance").stringValue
        // Pin the Mermaid theme to the resolved appearance (matchMedia can't see a forced appearance reliably).
        return document(html: html, options: o, hljsJS: assets.hljsJS, hljsCSS: dark ? assets.hljsDark : assets.hljsLight, mermaidJS: assets.mermaidJS)
            .replacingOccurrences(of: "theme: (window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches) ? 'dark' : 'default'",
                                  with: "theme: '\(dark ? "dark" : "default")'")
    }
}

private struct MarkdownPreviewView: View {
    @Bindable var session: ToolSession
    @State private var assets: WebPreviewAssets.Bundle?
    @Environment(\.colorScheme) private var scheme

    var document: String? {
        guard let out = session.output, let assets else { return nil }
        let appearance = session.option("appearance").stringValue
        return MarkdownPreviewTool.page(html: out.text, session: session, assets: assets, dark: appearance == "dark" || (appearance == "auto" && scheme == .dark))
    }

    /// In the colours of the screen it is part of the screen; in others it is a page of its own.
    private var drawn: String? {
        session.option("appearance").stringValue == "auto" ? document.map { MarkdownPreviewTool.flush($0, dark: scheme == .dark) } : nil
    }

    var body: some View {
        let words = session.output?.metadata.first { $0.label == "Words" }?.value
        let reading = session.output?.metadata.first { $0.label == "Reading time" }?.value
        let base = (session.inputFileName as NSString?)?.deletingPathExtension ?? "document"
        WebPreviewScreen(session: session, title: "Rendered Markdown", document: document, drawn: drawn, isWide: false, javascript: true,
                         appearance: session.option("appearance").stringValue,
                         exportName: base + ".html", hasBadges: words != nil || reading != nil) {
            if let words { Text("\(words) words").foregroundStyle(Palette.subtle) }
            if let reading { Text("\(reading) to read").foregroundStyle(Palette.subtle) }
        } optionMenu: {
            Toggle("Code highlighting", isOn: Binding(get: { session.option("highlight").boolValue },
                                                     set: { session.setOption("highlight", .bool($0)) }))
            Toggle("Mermaid diagrams", isOn: Binding(get: { session.option("mermaid").boolValue },
                                                    set: { session.setOption("mermaid", .bool($0)) }))
        }
        .task { assets = await WebPreviewAssets.load() }
    }
}

// MARK: - Registration

@MainActor
enum WebPreviewViews {
    static func register() {
        ToolViewRegistry.register(HTMLPreviewTool.id) { AnyView(HTMLPreviewView(session: $0)) }
        ToolViewRegistry.register(MarkdownPreviewTool.id) { AnyView(MarkdownPreviewView(session: $0)) }
    }
}


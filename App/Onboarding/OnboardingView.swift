import SwiftUI
import AppKit
import BitlatheCore
import BitlatheUI

/// Drives the welcome sheet. Shown once on first launch; reopened from Help > Show Welcome.
@MainActor
@Observable
final class OnboardingController {
    static let shared = OnboardingController()
    var isPresented = false
    /// The one window that shows it.
    private var host: ObjectIdentifier?

    func present(in model: AppModel) { host = ObjectIdentifier(model); isPresented = true }
    func isPresented(in model: AppModel) -> Bool { isPresented && host == ObjectIdentifier(model) }

    func presentIfFirstLaunch(in model: AppModel) {
        guard !isPresented else { return }
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "BLOnboarding") { present(in: model); return }
        // Screenshot harness runs of other tools must not be covered by the sheet.
        if UserDefaults.standard.string(forKey: "BLTool") != nil { return }
        #endif
        if !Settings.shared.onboardingCompleted { present(in: model) }
    }

    func finish() {
        Settings.shared.onboardingCompleted = true
        isPresented = false
    }
}

struct OnboardingView: View {
    @State private var page = 0
    @State private var settings = Settings.shared
    private let pageCount = 3
    var onFinish: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                switch page {
                case 0: DetectionDemoPage().transition(slide)
                case 1: ShortcutsPage().transition(slide)
                default: PrivacyPage(settings: settings).transition(slide)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, Space.xxl)
            .padding(.top, Space.xxl)

            HStack {
                // First page: Skip. Later pages: Back, so people can revisit a step.
                Button(page == 0 ? "Skip" : "Back") {
                    if page == 0 { onFinish() } else { withAnimation(Motion.animation(Motion.normal)) { page -= 1 } }
                }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.subtle)
                Spacer()
                HStack(spacing: Space.sm) {
                    ForEach(0..<pageCount, id: \.self) { i in
                        Circle().fill(i == page ? Palette.accent : Palette.secondary.opacity(0.3)).frame(width: 7, height: 7)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Step \(page + 1) of \(pageCount)")
                Spacer()
                Button(page == pageCount - 1 ? "Get started" : "Continue") { advance() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(MainButtonStyle())
            }
            .padding(Space.xl)
        }
        .frame(width: 580, height: 440)
        .themedText()
        .background(Theme.shown.isStandard ? Color.clear : Palette.chrome)
        // Nothing in the sheet has the keyboard, so Esc has to be the shortcut of a button.
        .background { Button("Close", action: onFinish).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) }
    }

    private var slide: AnyTransition {
        Motion.animation() == nil ? .identity : .opacity.combined(with: .offset(x: 24))
    }

    private func advance() {
        if page == pageCount - 1 { onFinish(); return }
        withAnimation(Motion.animation(Motion.normal)) { page += 1 }
    }
}

// MARK: - Shared page chrome

private struct PageHeader: View {
    let symbol: String?
    let title: String
    let subtitle: String
    var body: some View {
        VStack(spacing: Space.md) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(Palette.accent)
                    .accessibilityHidden(true)
            } else {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 64, height: 64)
                    .accessibilityHidden(true)
            }
            Text(title).font(.title.weight(.semibold)).multilineTextAlignment(.center)
            Text(subtitle).font(.body).foregroundStyle(Palette.subtle).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - 1. The box

/// The home page in miniature: what goes in the box, and the answer it gives.
private struct DetectionDemoPage: View {
    private struct Demo { let text: String; let symbol: String; let answer: String; let result: String }
    private let demos = [
        Demo(text: #"{"name":"bitlathe","fast":true}"#, symbol: "curlybraces", answer: "Formatted JSON", result: "{\n  \"name\": \"bitlathe\",\n  \"fast\": true\n}"),
        Demo(text: "sha256 of hello", symbol: "number", answer: "SHA-256 of “hello”", result: "2cf24dba5fb0a30e26e83b2ac5b9e29e\n1b161e5c1fa7425e73043362938b9824"),
        Demo(text: "1700000000", symbol: "clock", answer: "Date and time", result: "14 November 2023\n22:13:20 UTC"),
    ]
    @State private var index = 0
    private let timer = Timer.publish(every: 3.4, on: .main, in: .common).autoconnect()

    var body: some View {
        let demo = demos[index]
        VStack(spacing: Space.xl) {
            PageHeader(symbol: nil, title: "Paste anything, or just ask",
                       subtitle: "Bitlathe works out what it is and shows the answer.")
            VStack(alignment: .leading, spacing: Space.md) {
                Text(demo.text)
                    .font(Typography.captionMono)
                    .lineLimit(1).truncationMode(.middle)
                    .padding(Space.md)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.editorBackground, in: RoundedRectangle(cornerRadius: Radius.medium, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.medium, style: .continuous).strokeBorder(Palette.accent.opacity(0.55)))
                Label(demo.answer, systemImage: demo.symbol).font(.headline)
                Text(demo.result)
                    .font(Typography.captionMono).foregroundStyle(Palette.subtle)
                    .lineLimit(4, reservesSpace: true)
            }
            .id(index)
            .transition(.opacity)
            .padding(Space.lg)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: Radius.large, style: .continuous))
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
        }
        .onReceive(timer) { _ in
            guard let animation = Motion.animation(Motion.normal) else { return }
            withAnimation(animation) { index = (index + 1) % demos.count }
        }
        .onTapGesture { index = (index + 1) % demos.count }
    }
}

// MARK: - 2. Shortcuts

private struct ShortcutsPage: View {
    private let tips: [(keys: String, text: String)] = [
        ("⌘K", "Find any tool, or say what you want"),
        ("⌘↩", "Copy the answer"),
        ("⌘1  ⌘2", "Take one of the alternatives instead"),
        ("esc", "Step back: clear the box, or leave a tool"),
        ("⇧⌘H", "Home, from anywhere"),
    ]
    var body: some View {
        VStack(spacing: Space.xl) {
            PageHeader(symbol: "command", title: "⌘K reaches everything",
                       subtitle: "A few letters find any tool or action, and a request such as “2 uuids” works there too.")
            VStack(spacing: 0) {
                ForEach(Array(tips.enumerated()), id: \.offset) { i, tip in
                    HStack(spacing: Space.md) {
                        Text(tip.keys)
                            .font(.body.weight(.medium))
                            .frame(width: 84)
                            .padding(.vertical, Space.xs)
                            .background(Palette.raised, in: RoundedRectangle(cornerRadius: Radius.small))
                        Text(tip.text).font(.body)
                        Spacer()
                    }
                    .padding(.vertical, Space.sm)
                    if i < tips.count - 1 { Divider() }
                }
            }
            .padding(.horizontal, Space.lg).padding(.vertical, Space.xs)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: Radius.large))
            Spacer(minLength: 0)
        }
    }
}

// MARK: - 3. Privacy

private struct PrivacyPage: View {
    @Bindable var settings: BitlatheCore.Settings
    var body: some View {
        VStack(spacing: Space.xl) {
            PageHeader(symbol: "lock.shield", title: "Everything stays on this Mac",
                       subtitle: "What you paste is processed on this Mac and never sent anywhere. Choose how much Bitlathe remembers; change it any time in Settings.")
            VStack(spacing: 0) {
                choice("Look at the clipboard when Bitlathe comes forward",
                       detail: "Offers to open what you just copied. Nothing is stored.",
                       isOn: $settings.detectOnFocus)
                Divider()
                choice("Keep a history of what I run",
                       detail: "Lets you go back to earlier inputs. Stored only on this Mac; sensitive tools are excluded.",
                       isOn: $settings.historyEnabled)
            }
            .padding(.horizontal, Space.lg).padding(.vertical, Space.xs)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: Radius.large))
            Spacer(minLength: 0)
        }
    }

    private func choice(_ title: String, detail: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(title).font(.body)
                Text(detail).font(.caption).foregroundStyle(Palette.subtle).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)   // keep both rows on one leading edge
        }
        .toggleStyle(.switch)
        .padding(.vertical, Space.md)
    }
}

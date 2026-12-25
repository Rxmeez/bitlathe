import SwiftUI
import BitlatheCore

/// Every option for a tool, in the column beside it.
public struct InspectorOptions: View {
    @Bindable var session: ToolSession
    public init(session: ToolSession) { self.session = session }

    public var body: some View {
        let fields = session.visibleOptions
        if fields.isEmpty {
            Text("No options for the current settings").foregroundStyle(.secondary)
                .padding().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    section("Options", fields.filter { !$0.advanced })
                    section("Advanced", fields.filter(\.advanced))
                }
                .padding(Space.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ fields: [OptionField]) -> some View {
        if !fields.isEmpty {
            VStack(alignment: .leading, spacing: Space.sm) {
                Text(title).font(Typography.headline)
                OptionRows(fields: fields, session: session)
            }
        }
    }
}

/// The same, from a button, at home and in a tool.
public struct OptionsPopover: View {
    @Bindable var session: ToolSession
    let fields: [OptionField]

    init(session: ToolSession, fields: [OptionField]) { self.session = session; self.fields = fields }

    /// The options most people need. `hiding`: those that the screen offers in another way.
    public init(session: ToolSession, hiding: Set<String> = []) {
        self.init(session: session, fields: session.visibleOptions.filter { !$0.advanced && !hiding.contains($0.key) })
    }

    public var body: some View {
        OptionRows(fields: fields, session: session)
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)
            .frame(width: Layout.inspectorIdeal)
    }
}

/// Options one under another: names on the left, controls in a column on the right.
struct OptionRows: View {
    let fields: [OptionField]
    @Bindable var session: ToolSession
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { ForEach(fields) { OptionRow(field: $0, session: session) } }
    }
}

/// A generator's options, in the place where other tools have their source.
struct OptionsColumn: View {
    @Bindable var session: ToolSession
    @State private var showsAdvanced = false

    var body: some View {
        // No taller than its options, and scrolling when the window is too low for them.
        ViewThatFits(in: .vertical) {
            list
            ScrollView { list }.scrollBounceBehavior(.basedOnSize)
        }
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: Radius.large, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Radius.large, style: .continuous))
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var list: some View {
        let advanced = session.visibleOptions.filter(\.advanced)
        return VStack(alignment: .leading, spacing: 0) {
            OptionRows(fields: session.visibleOptions.filter { !$0.advanced }, session: session)
            if !advanced.isEmpty {
                if showsAdvanced { OptionRows(fields: advanced, session: session) }
                Button { withAnimation(Motion.animation(Motion.normal)) { showsAdvanced.toggle() } } label: {
                    HStack(spacing: Space.xs) {
                        Text(showsAdvanced ? "Fewer options" : "More options")
                        Image(systemName: "chevron.down").imageScale(.small).rotationEffect(.degrees(showsAdvanced ? 180 : 0))
                    }
                    .font(.callout)
                    .padding(.horizontal, Space.sm)
                }
                .buttonStyle(QuietButtonStyle())
                .padding(.leading, -Space.sm)
                .padding(.top, Space.xs)
            }
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
    }
}

private struct OptionRow: View {
    let field: OptionField
    @Bindable var session: ToolSession

    var body: some View {
        let value = session.binding(field.key)
        Group {
            switch field.kind {
            case .toggle: beside(width: nil) { Toggle(field.label, isOn: value.bool).toggleStyle(.switch).controlSize(.small).labelsHidden() }
            case .picker(let choices), .segmented(let choices):
                beside {
                    Picker(field.label, selection: value.string) { ForEach(choices) { Text($0.label).tag($0.value) } }
                        .labelsHidden().pickerStyle(.menu).fillsItsPlace()
                }
            case .stepper(let low, let high, let step): beside { NumberField(field: field, value: value.int, range: low...high, step: step) }
            case .slider(let low, let high):
                beside {
                    HStack(spacing: Space.sm) {
                        Slider(value: value.double, in: low...high).labelsHidden()
                        Text(String(format: "%.2f", value.wrappedValue.doubleValue)).monospacedDigit().foregroundStyle(Palette.subtle)
                    }
                }
            case .text(let placeholder):
                below { TextField(field.label, text: value.string, prompt: Text(verbatim: placeholder)).textFieldStyle(.roundedBorder).font(.system(.callout, design: .monospaced)) }
            case .secret(let placeholder):
                below { SecureField(field.label, text: value.string, prompt: Text(verbatim: placeholder)).textFieldStyle(.roundedBorder) }
            case .multiline(let placeholder):
                below {
                    TextEditor(text: value.string)
                        .font(.system(.callout, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .padding(Space.xs)
                        .frame(minHeight: 90, maxHeight: 180)
                        .background(Palette.editorBackground, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
                        .overlay(alignment: .topLeading) {
                            if value.wrappedValue.stringValue.isEmpty {
                                Text(placeholder).foregroundStyle(Palette.subtle).padding(Space.sm).allowsHitTesting(false)
                            }
                        }
                }
            }
        }
        .font(.callout)
        .help(field.help ?? field.label)
    }

    private func beside<C: View>(width: CGFloat? = Layout.optionControl, @ViewBuilder _ control: () -> C) -> some View {
        HStack(spacing: Space.sm) {
            Text(field.label).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            control().frame(width: width, alignment: .trailing)
        }
        .frame(minHeight: Layout.optionBarHeight)
    }

    /// Text needs the whole width.
    private func below<C: View>(@ViewBuilder _ control: () -> C) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(field.label)
            control().labelsHidden()
            if let help = field.help { Text(help).font(.caption).foregroundStyle(Palette.subtle).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(.vertical, Space.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private extension View {
    /// Menus as wide as one another, rather than each as wide as what is chosen in it.
    @ViewBuilder
    func fillsItsPlace() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) { buttonSizing(.flexible) } else { self }
        #else
        self
        #endif
    }
}

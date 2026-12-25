import SwiftUI
import BitlatheCore

/// Renders a tool's declarative `OptionField`s as one calm row (or a form). The first few stay in view, as many as fit
/// whole; the rest are behind the options button, so nothing is ever cut short.
public struct OptionBar: View {
    @Bindable var session: ToolSession
    let advanced: Bool
    let asForm: Bool
    /// Option keys not to show (the Smart Box offers a formatter's modes as actions instead).
    let hiding: Set<String>
    @State private var showsRest = false

    public init(session: ToolSession, advanced: Bool = false, asForm: Bool = false, hiding: Set<String> = []) {
        self.session = session
        self.advanced = advanced
        self.asForm = asForm
        self.hiding = hiding
    }

    var fields: [OptionField] {
        visible.filter { $0.advanced == advanced }
    }
    /// The filter line under a result has the query, so it is not an option as well.
    private var visible: [OptionField] {
        session.tool.optionFields.filter { f in
            f.isVisible(among: session.tool.optionFields) { session.option($0).stringValue } && !hiding.contains(f.key) && f.key != "query"
        }
    }

    /// More than this in a row is a control panel.
    static let inView = 4

    public var body: some View {
        if advanced || asForm {
            if !fields.isEmpty {
                Section(advanced ? "Advanced" : "Options") {
                    ForEach(fields) { f in OptionControl(field: f, session: session, compact: false) }
                }
            }
        } else if !visible.isEmpty {
            ViewThatFits(in: .horizontal) {
                ForEach(Array(stride(from: min(fields.count, Self.inView), through: 0, by: -1)), id: \.self) { row(showing: $0) }
            }
            .padding(.horizontal, Space.lg)
            .frame(maxWidth: .infinity, minHeight: Layout.optionBarHeight, alignment: .leading)
            .padding(.bottom, Space.sm)
        }
    }

    private func row(showing count: Int) -> some View {
        let shown = fields.prefix(count), keys = Set(shown.map(\.key))
        let rest = visible.filter { !keys.contains($0.key) }
        return HStack(spacing: Space.lg) {
            ForEach(shown) { f in OptionControl(field: f, session: session, compact: true) }
            if !rest.isEmpty { restButton(rest, alone: shown.isEmpty) }
        }
        .fixedSize()
    }

    private func restButton(_ rest: [OptionField], alone: Bool) -> some View {
        // A change nobody can see is a puzzle later, so the button says when something behind it is not as it came.
        let changed = rest.filter { session.option($0.key) != $0.defaultValue }.count
        return Button { showsRest.toggle() } label: {
            HStack(spacing: Space.xs) {
                Image(systemName: "slider.horizontal.3")
                Text(alone ? "Options" : "More options")
                if changed > 0 { Text("\(changed) set").foregroundStyle(Palette.accent) }
            }
            .font(.callout)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(Palette.subtle)
        .help("Options that are not shown here")
        .popover(isPresented: $showsRest, arrowEdge: .bottom) {
            OptionRows(fields: rest, session: session)
                .padding(.vertical, Space.sm)
                .frame(width: Layout.inspectorIdeal)
        }
    }
}

struct OptionControl: View {
    let field: OptionField
    @Bindable var session: ToolSession
    let compact: Bool

    var binding: Binding<OptionValue> {
        Binding(get: { session.option(field.key) }, set: { session.setOption(field.key, $0) })
    }
    var stringBinding: Binding<String> {
        Binding(get: { binding.wrappedValue.stringValue }, set: { binding.wrappedValue = .string($0) })
    }
    var boolBinding: Binding<Bool> {
        Binding(get: { binding.wrappedValue.boolValue }, set: { binding.wrappedValue = .bool($0) })
    }
    var intBinding: Binding<Int> {
        Binding(get: { binding.wrappedValue.intValue }, set: { binding.wrappedValue = .int($0) })
    }
    var doubleBinding: Binding<Double> {
        Binding(get: { binding.wrappedValue.doubleValue }, set: { binding.wrappedValue = .double($0) })
    }

    var body: some View {
        Group {
            switch field.kind {
            case .text(let placeholder) where !compact:
                TextField(field.label, text: stringBinding, prompt: Text(verbatim: placeholder))
                    .font(.system(.callout, design: .monospaced))
                    .lineLimit(1)
                    .frame(minWidth: 0, maxWidth: .infinity)
            case .secret(let placeholder) where !compact:
                SecureField(field.label, text: stringBinding, prompt: Text(placeholder))
            case .stepper(let min, let max, let step) where !compact:
                Stepper(value: intBinding, in: min...max, step: step) {
                    HStack { Text(field.label); Spacer(); Text("\(intBinding.wrappedValue)").monospacedDigit().foregroundStyle(.secondary) }
                }
            case .segmented(let choices) where !compact:
                Picker(field.label, selection: stringBinding) { ForEach(choices) { Text($0.label).tag($0.value) } }
                    .pickerStyle(.menu)
            case .toggle:
                if compact {
                    Toggle(field.label, isOn: boolBinding).toggleStyle(.checkbox)
                } else {
                    Toggle(field.label, isOn: boolBinding).toggleStyle(.switch)
                }
            case .picker(let choices):
                HStack(spacing: Space.xs) {
                    if compact { Text(field.label).font(.callout).foregroundStyle(Palette.subtle) }
                    Picker(field.label, selection: stringBinding) {
                        ForEach(choices) { Text($0.label).tag($0.value) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                }
            case .segmented(let choices):
                Picker(field.label, selection: stringBinding) {
                    ForEach(choices) { Text($0.label).tag($0.value) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .accessibilityLabel(field.label)
            case .stepper(let min, let max, let step):
                HStack(spacing: Space.xs) {
                    Text(field.label).font(.callout).foregroundStyle(Palette.subtle)
                    TextField("", value: intBinding, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: Space.xxxl + Space.xs)
                        .multilineTextAlignment(.trailing)
                    Stepper("", value: intBinding, in: min...max, step: step).labelsHidden()
                }
            case .slider(let min, let max):
                HStack(spacing: Space.xs) {
                    Text(field.label).font(.callout).foregroundStyle(Palette.subtle)
                    Slider(value: doubleBinding, in: min...max).frame(width: compact ? 100 : 200)
                    Text(String(format: "%.2f", doubleBinding.wrappedValue)).font(.caption.monospacedDigit()).frame(width: 36)
                }
            case .text(let placeholder):
                HStack(spacing: Space.xs) {
                    Text(field.label).font(.callout).foregroundStyle(Palette.subtle)
                    TextField(placeholder, text: stringBinding)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: compact ? 170 : nil)
                        .frame(minWidth: compact ? nil : 240)
                        .font(.system(.callout, design: .monospaced))
                }
            case .secret(let placeholder):
                HStack(spacing: Space.xs) {
                    Text(field.label).font(.callout).foregroundStyle(Palette.subtle)
                    SecureField(placeholder, text: stringBinding)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: compact ? 170 : nil)
                        .frame(minWidth: compact ? nil : 240)
                }
            case .multiline(let placeholder):
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(field.label).font(.callout).foregroundStyle(Palette.subtle)
                    TextEditor(text: stringBinding)
                        .font(Typography.mono)
                        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 80)
                        .overlay(alignment: .topLeading) {
                            if stringBinding.wrappedValue.isEmpty {
                                Text(placeholder).foregroundStyle(Palette.subtle).padding(Space.xs).allowsHitTesting(false)
                            }
                        }
                }
            }
        }
        .help(field.help ?? field.label)
    }
}

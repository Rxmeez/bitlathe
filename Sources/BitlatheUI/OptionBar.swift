import SwiftUI
import BitlatheCore

extension ToolSession {
    /// The options that mean something with the others as they are. The filter line under a result has the query, so that
    /// is not an option as well.
    var visibleOptions: [OptionField] {
        tool.optionFields.filter { f in f.key != "query" && f.isVisible(among: tool.optionFields) { option($0).stringValue } }
    }

    func binding(_ key: String) -> Binding<OptionValue> { Binding(get: { self.option(key) }, set: { self.setOption(key, $0) }) }
}

extension Binding where Value == OptionValue {
    var string: Binding<String> { Binding<String>(get: { wrappedValue.stringValue }, set: { wrappedValue = .string($0) }) }
    var bool: Binding<Bool> { Binding<Bool>(get: { wrappedValue.boolValue }, set: { wrappedValue = .bool($0) }) }
    var int: Binding<Int> { Binding<Int>(get: { wrappedValue.intValue }, set: { wrappedValue = .int($0) }) }
    var double: Binding<Double> { Binding<Double>(get: { wrappedValue.doubleValue }, set: { wrappedValue = .double($0) }) }
}

/// A tool's options as one calm row. The first few stay in view, as many as fit whole; the rest are behind the options
/// button, so nothing is ever cut short and nothing wraps.
public struct OptionBar: View {
    @Bindable var session: ToolSession
    @State private var showsRest = false

    public init(session: ToolSession) { self.session = session }

    static func applies(to session: ToolSession) -> Bool { !session.visibleOptions.isEmpty }

    /// More than this in a row is a control panel.
    static let inView = 4

    public var body: some View {
        let basic = session.visibleOptions.filter { !$0.advanced }
        ViewThatFits(in: .horizontal) {
            ForEach(Array(stride(from: min(basic.count, Self.inView), through: 0, by: -1)), id: \.self) { row(basic.prefix($0)) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ shown: ArraySlice<OptionField>) -> some View {
        let keys = Set(shown.map(\.key))
        let rest = session.visibleOptions.filter { !keys.contains($0.key) }
        return HStack(spacing: Space.lg) {
            ForEach(shown) { OptionControl(field: $0, session: session) }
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
            .padding(.horizontal, Space.sm)
        }
        .buttonStyle(QuietButtonStyle(isOn: showsRest))
        .help("Options that are not shown here")
        .popover(isPresented: $showsRest, arrowEdge: .bottom) { OptionsPopover(session: session, fields: rest) }
    }
}

/// One option in that row: its name, then its control.
private struct OptionControl: View {
    let field: OptionField
    @Bindable var session: ToolSession
    private static let fieldWidth: CGFloat = 170, sliderWidth: CGFloat = 100

    /// "Encode | Decode" says what it is. "L | M | Q | H" does not.
    private var namesItself: Bool { ["mode", "direction"].contains(field.key) }

    var body: some View {
        let value = session.binding(field.key)
        HStack(spacing: Space.sm) {
            if case .toggle = field.kind { EmptyView() } else if !namesItself { Text(field.label).foregroundStyle(Palette.subtle) }
            switch field.kind {
            case .toggle: Toggle(field.label, isOn: value.bool).toggleStyle(.checkbox)
            case .picker(let choices): picker(choices, value).pickerStyle(.menu).tint(Palette.subtle)
            case .segmented(let choices): picker(choices, value).pickerStyle(.segmented)
            case .stepper(let low, let high, let step): NumberField(field: field, value: value.int, range: low...high, step: step)
            case .slider(let low, let high):
                Slider(value: value.double, in: low...high).frame(width: Self.sliderWidth).accessibilityLabel(field.label)
                Text(String(format: "%.2f", value.wrappedValue.doubleValue)).foregroundStyle(Palette.subtle).monospacedDigit()
            case .text(let placeholder), .multiline(let placeholder):
                TextField(field.label, text: value.string, prompt: Text(verbatim: placeholder)).textFieldStyle(.roundedBorder).labelsHidden()
                    .font(.system(.callout, design: .monospaced)).frame(width: Self.fieldWidth)
            case .secret(let placeholder):
                SecureField(field.label, text: value.string, prompt: Text(verbatim: placeholder)).textFieldStyle(.roundedBorder).labelsHidden().frame(width: Self.fieldWidth)
            }
        }
        .font(.callout)
        .fixedSize()
        .help(field.help ?? field.label)
    }

    private func picker(_ choices: [OptionChoice], _ value: Binding<OptionValue>) -> some View {
        Picker(field.label, selection: value.string) { ForEach(choices) { Text($0.label).tag($0.value) } }.labelsHidden().accessibilityLabel(field.label)
    }
}

struct NumberField: View {
    let field: OptionField
    let value: Binding<Int>
    let range: ClosedRange<Int>
    let step: Int
    var body: some View {
        HStack(spacing: Space.xs) {
            TextField(field.label, value: value, format: .number).textFieldStyle(.roundedBorder).labelsHidden()
                .multilineTextAlignment(.trailing).frame(width: Space.xxxl + Space.lg)
            Stepper(field.label, value: value, in: range, step: step).labelsHidden()
        }
    }
}

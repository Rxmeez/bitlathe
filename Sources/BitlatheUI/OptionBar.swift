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
    @Environment(\.optionsInInspector) private var optionsInInspector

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
            ForEach(Array(shown.enumerated()), id: \.element.key) { i, field in
                OptionControl(field: field, session: session).tabStop("option \(field.key)", order: 10 + i, label: field.label, press: next(field))
            }
            // The inspector has the rest of them while it shows options.
            if !rest.isEmpty, !optionsInInspector { restButton(rest, alone: shown.isEmpty) }
        }
        .fixedSize()
        .onAppear { session.optionsInRow = keys }
        .onChange(of: keys) { session.optionsInRow = keys }
        .onDisappear { if session.optionsInRow == keys { session.optionsInRow = [] } }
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
        // Alone it starts the row, where its words line up with the title rather than its edge.
        .padding(.leading, alone ? -Space.sm : 0)
        .help("Options that are not shown here")
        .popover(isPresented: $showsRest, arrowEdge: .bottom) { OptionsPopover(session: session, fields: rest) }
        .tabStop("options", order: 30, label: alone ? "Options" : "More options")
    }

    /// With the keyboard a switch goes to the other side, and a row of choices to the next one.
    private func next(_ field: OptionField) -> (() -> Void)? {
        let value = session.option(field.key)
        switch field.kind {
        case .toggle: return { session.setOption(field.key, .bool(!value.boolValue)) }
        case .segmented(let choices):
            guard let at = choices.firstIndex(where: { $0.value == value.stringValue }) else { return nil }
            return {
                let choice = choices[(at + 1) % choices.count]
                session.setOption(field.key, .string(choice.value))
                Announcement.post(choice.label)
            }
        default: return nil
        }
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
            case .picker(let choices): ChoiceMenu(field.label, choices, selection: value.string)
            case .segmented(let choices):
                ChoiceSegments(field.label, choices, selection: value.string)
            case .stepper(let low, let high, let step): NumberField(field: field, value: value.int, range: low...high, step: step)
            case .slider(let low, let high):
                Slider(value: value.double, in: low...high).frame(width: Self.sliderWidth).accessibilityLabel(field.label)
                Text(String(format: "%.2f", value.wrappedValue.doubleValue)).foregroundStyle(Palette.subtle).monospacedDigit()
            case .text(let placeholder), .multiline(let placeholder):
                QuietField(field.label, text: value.string, example: placeholder).frame(width: Self.fieldWidth)
            case .secret(let placeholder):
                QuietField(field.label, text: value.string, example: placeholder, isSecret: true).frame(width: Self.fieldWidth)
            }
        }
        .font(.callout)
        .fixedSize()
        .help(field.help ?? field.label)
    }
}

struct NumberField: View {
    let field: OptionField
    let value: Binding<Int>
    let range: ClosedRange<Int>
    let step: Int
    @FocusState private var hasFocus: Bool

    var body: some View {
        HStack(spacing: 0) {
            TextField(field.label, value: value, format: .number).textFieldStyle(.plain).labelsHidden()
                .font(.callout.monospacedDigit())
                .multilineTextAlignment(.trailing)
                .focused($hasFocus)
                .onKeyPress(.upArrow) { change(1); return .handled }
                .onKeyPress(.downArrow) { change(-1); return .handled }
                .accessibilityLabel(field.label)
                .accessibilityAdjustableAction { change($0 == .increment ? 1 : -1) }
                .padding(.leading, Space.sm)
            VStack(spacing: 0) {
                arrow("chevron.up", 1).disabled(value.wrappedValue >= range.upperBound)
                arrow("chevron.down", -1).disabled(value.wrappedValue <= range.lowerBound)
            }
            .frame(width: Space.xl)
            // The number itself can be turned up and down with the same keys and the same words.
            .accessibilityHidden(true)
        }
        .fieldBox(hasFocus: hasFocus)
        .frame(width: Self.width)
    }

    private static let width: CGFloat = 88

    private func change(_ by: Int) { value.wrappedValue = min(max(value.wrappedValue + by * step, range.lowerBound), range.upperBound) }

    private func arrow(_ symbol: String, _ by: Int) -> some View {
        Button { change(by) } label: {
            Image(systemName: symbol).font(.system(size: Space.sm, weight: .semibold)).foregroundStyle(Palette.subtle)
                .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .focusable(false)
    }
}

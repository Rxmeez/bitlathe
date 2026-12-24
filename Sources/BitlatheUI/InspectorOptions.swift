import SwiftUI
import BitlatheCore

/// Every option for a tool, stacked vertically for a narrow inspector column.
/// Unlike `Form`, it never asks for more width than the column offers.
public struct InspectorOptions: View {
    @Bindable var session: ToolSession
    public init(session: ToolSession) { self.session = session }

    private func visible(_ f: OptionField) -> Bool {
        f.isVisible(among: session.tool.optionFields) { session.option($0).stringValue }
    }

    public var body: some View {
        let fields = session.tool.optionFields.filter(visible)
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
                    .background(Palette.editorBackground, in: RoundedRectangle(cornerRadius: Radius.medium, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.medium, style: .continuous).strokeBorder(Palette.edge))
            }
        }
    }
}

/// Options one under another, label left and control right.
struct OptionRows: View {
    let fields: [OptionField]
    @Bindable var session: ToolSession
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(fields) { f in
                InspectorOptionRow(field: f, session: session)
                    .padding(.horizontal, Space.md)
                    .padding(.vertical, Space.sm)
            }
        }
    }
}

/// A generator's options, in the place where other tools have their source.
struct OptionsColumn: View {
    @Bindable var session: ToolSession
    @State private var showsAdvanced = false

    var body: some View {
        let fields = session.tool.optionFields.filter { f in f.isVisible(among: session.tool.optionFields) { session.option($0).stringValue } }
        let advanced = fields.filter(\.advanced)
        VStack(spacing: 0) {
            CardHeader("Options", surface: .source)
            ScrollView {
                VStack(alignment: .leading, spacing: Space.sm) {
                    OptionRows(fields: fields.filter { !$0.advanced }, session: session)
                    if !advanced.isEmpty {
                        Button { withAnimation(Motion.animation(Motion.normal)) { showsAdvanced.toggle() } } label: {
                            Label(showsAdvanced ? "Fewer options" : "More options", systemImage: showsAdvanced ? "chevron.up" : "chevron.down")
                                .font(.callout)
                        }
                        .buttonStyle(.borderless).foregroundStyle(Palette.subtle)
                        .padding(.horizontal, Space.md).padding(.vertical, Space.xs)
                        if showsAdvanced { OptionRows(fields: advanced, session: session) }
                    }
                }
                .padding(.horizontal, Space.xs)
                .padding(.bottom, Space.md)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

struct InspectorOptionRow: View {
    let field: OptionField
    @Bindable var session: ToolSession

    private var string: Binding<String> {
        Binding(get: { session.option(field.key).stringValue }, set: { session.setOption(field.key, .string($0)) })
    }
    private var bool: Binding<Bool> {
        Binding(get: { session.option(field.key).boolValue }, set: { session.setOption(field.key, .bool($0)) })
    }
    private var int: Binding<Int> {
        Binding(get: { session.option(field.key).intValue }, set: { session.setOption(field.key, .int($0)) })
    }
    private var double: Binding<Double> {
        Binding(get: { session.option(field.key).doubleValue }, set: { session.setOption(field.key, .double($0)) })
    }

    var body: some View {
        Group {
            switch field.kind {
            case .toggle:
                Toggle(isOn: bool) { Text(field.label).frame(maxWidth: .infinity, alignment: .leading) }
                    .toggleStyle(.switch)
                    .controlSize(.small)
            case .picker(let choices), .segmented(let choices):
                let picker = Picker(field.label, selection: string) { ForEach(choices) { Text($0.label).tag($0.value) } }
                    .labelsHidden()
                    .pickerStyle(.menu)
                // Label beside the control, or above it where the column is too narrow for both.
                ViewThatFits(in: .horizontal) {
                    beside { picker.fixedSize() }
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text(field.label)
                        picker.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            case .stepper(let lo, let hi, let step):
                let number = HStack {
                    TextField("", value: int, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 64)
                    Stepper("", value: int, in: lo...hi, step: step).labelsHidden()
                }
                ViewThatFits(in: .horizontal) {
                    beside { number }
                    VStack(alignment: .leading, spacing: Space.xs) { Text(field.label); number }
                }
            case .slider(let lo, let hi):
                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack { Text(field.label); Spacer(); Text(String(format: "%.2f", double.wrappedValue)).monospacedDigit().foregroundStyle(.secondary) }
                    Slider(value: double, in: lo...hi).labelsHidden()
                }
            case .text(let placeholder):
                stacked { TextField(field.label, text: string, prompt: Text(placeholder)).textFieldStyle(.roundedBorder).font(.system(.callout, design: .monospaced)).labelsHidden() }
            case .secret(let placeholder):
                stacked { SecureField(field.label, text: string, prompt: Text(placeholder)).textFieldStyle(.roundedBorder).labelsHidden() }
            case .multiline(let placeholder):
                stacked {
                    TextEditor(text: string)
                        .font(.system(.callout, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .padding(Space.xs)
                        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 90, maxHeight: 180)
                        .background(Palette.raised, in: RoundedRectangle(cornerRadius: Radius.small))
                        .overlay(alignment: .topLeading) {
                            if string.wrappedValue.isEmpty {
                                Text(placeholder).font(.callout).foregroundStyle(Palette.subtle).padding(Space.sm).allowsHitTesting(false)
                            }
                        }
                }
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(field.help ?? field.label)
    }

    private func beside<C: View>(@ViewBuilder _ control: () -> C) -> some View {
        HStack {
            Text(field.label).lineLimit(1).fixedSize()
            Spacer(minLength: Space.sm)
            control()
        }
    }

    private func stacked<C: View>(@ViewBuilder _ control: () -> C) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(field.label)
            control().frame(maxWidth: .infinity, alignment: .leading)
            if let help = field.help { Text(help).font(.caption).foregroundStyle(Palette.subtle).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

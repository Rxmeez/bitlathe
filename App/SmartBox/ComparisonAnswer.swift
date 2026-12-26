import SwiftUI
import BitlatheCore
import BitlatheUI
import BitlatheTools

/// A request that names both texts (`compare "a" and "b"`) is answered in the box: the marked differences, right there.
/// The tool's own screen is a key away for anything longer.
extension SmartBox.Action {
    var isComparison: Bool { tool.id == "text.diff" && inputOverride != nil && secondaryInput != nil }

    /// "compare two texts": both are still to come.
    var awaitsTwoTexts: Bool { tool.id == "text.diff" && opensTool && inputOverride == nil && secondaryInput == nil }

    /// Marking words is what the comparison does by itself. Asked for by name it would stick to the tool's screen, and
    /// keep it from noticing JSON later.
    var screenOptions: OptionValues {
        guard isComparison, options["granularity"]?.stringValue != "json" else { return options }
        return options.merging(["granularity": .string("auto")]) { _, new in new }
    }
}

extension ToolSession {
    /// Runs once with both texts, so the first answer is not about half of them.
    convenience init(comparison action: SmartBox.Action) {
        self.init(tool: action.tool, options: action.screenOptions.merging(["surface": .bool(true)]) { _, new in new })
        secondaryText = action.secondaryInput ?? ""
        inputText = action.inputOverride ?? ""
        scheduleRun(immediate: true)
    }
}

struct ComparisonAnswer: View {
    let session: ToolSession
    let width: CGFloat

    var body: some View {
        DiffPreview(original: session.inputText, changed: session.secondaryText, granularity: session.option("granularity").stringValue)
            .frame(width: width)
            .padding(.bottom, Space.sm)
    }
}

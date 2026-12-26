import SwiftUI
import BitlatheCore
import BitlatheUI

/// Tells VoiceOver what the box came up with: the answer, or the choices when there is not one. It draws nothing.
struct SpokenAnswer: View {
    let model: SmartBoxModel

    private struct Moment: Equatable {
        let screen: SmartBoxModel.Screen
        let action: String?
        let runs: Int
        let isBusy: Bool
    }

    var body: some View {
        Color.clear
            .accessibilityHidden(true)
            .announces(at: Moment(screen: model.screen, action: model.shown?.action.key, runs: model.shown?.result?.runCount ?? 0,
                                  isBusy: model.isTypingNow || model.holdsChoices)) { text }
    }

    private var text: String? {
        switch model.screen {
        case .answer: answer
        case .unsure where !model.holdsChoices: choices
        default: nil
        }
    }

    private var answer: String? {
        guard let shown = model.shown else { return nil }
        let error = shown.error
        // Not finished rather than wrong, as on the screen.
        if error != nil, model.isTypingNow { return nil }
        if error == nil, model.analysis?.isSensitive == true || model.maskedFirstLine != nil { return "\(AnswerText.title(shown.action)). Contains a secret" }
        if let session = shown.result, shown.chain == nil,
           let verdict = SmartBox.verdict(session.tool, options: session.options, output: session.output, failed: error != nil) {
            return error.map { "\(verdict.title). \($0.message)" } ?? verdict.title
        }
        guard error != nil else { return Spoken.answer(AnswerText.title(shown.action), shown.result) }
        return Spoken.answer(shown.action.formatsInPlace ? "\(AnswerText.noun(shown.action.tool)) with a mistake" : "This did not work", shown.result, error: error)
    }

    private var choices: String? {
        guard let analysis = model.analysis, let first = analysis.actions.first else { return nil }
        let title = model.isReconsidering ? "What is it, then?" : SmartBox.introduction(to: model.text, analysis).title
        return "\(title). Choices, the first is \(ChoiceText.spoken(first))"
    }
}

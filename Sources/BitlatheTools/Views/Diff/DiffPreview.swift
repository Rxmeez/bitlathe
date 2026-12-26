import SwiftUI
import BitlatheCore
import BitlatheUI

/// The marked differences between two texts, to read and copy from, inside something else (the Smart Box's answer). It is as
/// tall as it needs to be and no taller than the room there is.
public struct DiffPreview: View {
    let original: String
    let changed: String
    let granularity: String
    @State private var report: DiffReport?
    @State private var height: CGFloat = 0
    @State private var width: CGFloat = 0
    @State private var expanded: Set<Int> = []
    @State private var canvas = DiffCanvasController()

    public init(original: String, changed: String, granularity: String = "auto") {
        self.original = original
        self.changed = changed
        self.granularity = granularity
    }

    /// Two single lines, as a diff writes them. For anything longer a patch says more, and it is nil.
    public nonisolated static func lineText(_ a: String, _ b: String) -> String? {
        guard a != b, !a.contains(where: \.isNewline), !b.contains(where: \.isNewline) else { return nil }
        return "- \(a)\n+ \(b)"
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            if let report {
                HStack(spacing: Space.sm) {
                    if report.model.isIdentical { Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.success).accessibilityHidden(true) }
                    Text(summary(report)).foregroundStyle(Palette.subtle)
                }
                .font(.callout)
                DiffCanvas(report: report, unified: isUnified(report), context: 3, expanded: expanded, currentBlock: nil, config: .current, controller: canvas,
                           actions: DiffCanvasActions(expand: { expanded.insert($0) }, copyPatch: { copyPatch(report) }, copySide: { Clipboard.copy($0 == .original ? original : changed) }),
                           isPreview: true, onHeight: { height = $0 })
                    .frame(maxHeight: max(height, 1))
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(Palette.edge).allowsHitTesting(false))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: settings) {
            let s = settings
            let r = await Task.detached(priority: .userInitiated) { DiffComputer.compute(s) }.value
            if !Task.isCancelled { expanded = []; report = r }
        }
    }

    private var settings: DiffSettings { DiffSettings(a: original, b: changed, granularity: granularity) }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Radius.medium, style: .continuous) }

    /// One line under the other shows a changed word best; whole texts go side by side when there is room.
    private func isUnified(_ r: DiffReport) -> Bool { max(r.model.leftCount, r.model.rightCount) == 1 || width < DiffState.narrow }

    private func summary(_ r: DiffReport) -> String {
        if r.model.isIdentical { return "\(DiffWording.identicalTitle(r)). \(r.footnote ?? DiffWording.identical(r))" }
        if !r.mistakes.isEmpty { return "\(DiffWording.summary(r)). \(DiffWording.mistakes(r)), so compared as text" }
        return DiffWording.summary(r) + (r.basis == .json ? ", compared as JSON" : "") + (r.unseen.map { ". \($0)" } ?? "")
    }

    private func copyPatch(_ r: DiffReport) {
        if let lines = Self.lineText(original, changed) { return Clipboard.copy(lines) }
        let patch = DiffEngine.unified(r.left, r.right, nameA: "Original", nameB: "Changed")
        if !patch.isEmpty { Clipboard.copy(patch, toast: "Copied as a patch") }
    }
}

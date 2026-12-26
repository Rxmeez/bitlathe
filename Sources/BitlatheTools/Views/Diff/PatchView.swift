import SwiftUI
import BitlatheCore
import BitlatheUI

/// A patch by itself, drawn like a comparison: each file with its name, what became of it and its counts, and changed words marked.
public struct PatchView: View {
    let text: String
    @State private var report: DiffReport?
    @State private var canvas = DiffCanvasController()
    @State private var height: CGFloat = 0
    @State private var width: CGFloat = 0

    public init(_ text: String) { self.text = text }

    /// Whether there is anything to show so. A patch of a merge has two old sides, and stays text.
    public nonisolated static func reads(_ text: String) -> Bool { DiffTool.detect(text) != nil && PatchFile.read(text) != nil }

    public var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            if let report {
                // One file says all of it in its own line.
                if (report.patch?.count ?? 0) > 1 { Text(DiffWording.summary(report)).font(.callout).foregroundStyle(Palette.subtle) }
                PatchCanvas(report: report, unified: PatchLayout.isUnified(report, width: width), controller: canvas, copy: { Clipboard.copy(text, toast: "Copied the patch") }, onHeight: { height = $0 })
                    .frame(maxHeight: max(height, 1))
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(Palette.edge).allowsHitTesting(false))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: text) {
            let s = text
            let r = await Task.detached(priority: .userInitiated) { DiffComputer.patch(s) }.value
            if !Task.isCancelled { report = r }
        }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Radius.medium, style: .continuous) }
}

struct PatchCanvas: View {
    let report: DiffReport
    let unified: Bool
    let controller: DiffCanvasController
    let copy: () -> Void
    /// Given inside something else, where it is only as tall as it needs to be.
    var onHeight: ((CGFloat) -> Void)?
    var currentBlock: Int?
    var select: (Int) -> Void = { _ in }

    var body: some View {
        DiffCanvas(report: report, unified: unified, context: nil, expanded: [], currentBlock: currentBlock, config: .current, controller: controller,
                   actions: DiffCanvasActions(select: select, copyPatch: copy), isPreview: onHeight != nil, onHeight: onHeight)
    }
}

enum PatchLayout {
    /// Side by side when the lines have room there. Nobody chose this layout, so it must not wrap what fits in one column.
    @MainActor static func isUnified(_ r: DiffReport, width: CGFloat) -> Bool {
        guard width >= DiffState.narrow, r.model.edited > 0 else { return true }
        let letter = ("0" as NSString).size(withAttributes: [.font: EditorConfig.current.font]).width
        return CGFloat(r.longestLine + 8) * letter > width / 2
    }
}

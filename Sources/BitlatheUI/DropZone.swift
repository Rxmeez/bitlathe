import SwiftUI
import AppKit
import UniformTypeIdentifiers
import BitlatheCore

// MARK: - Drop handling

extension ToolSession {
    /// Whether this tool can take an image as input (image tools, and text tools with a "read" mode like QR / barcode).
    public var acceptsImages: Bool {
        if tool.io.input == .image { return true }
        return tool.optionFields.contains { field in
            guard field.key == "mode", case .segmented(let choices) = field.kind else { return false }
            return choices.contains { $0.value == "read" }
        }
    }

    /// Handles providers from a SwiftUI drop: file URLs (Finder) first, then raw image data (Safari, screenshots).
    @discardableResult
    func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        if let p = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) {
            p.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let url: URL? = (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) } ?? (item as? URL)
                guard let url else { return }
                Task { @MainActor [weak self] in self?.load(urls: [url]) }
            }
            return true
        }
        if let p = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }) {
            p.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                guard let data else { return }
                Task { @MainActor [weak self] in self?.loadDroppedImage(data) }
            }
            return true
        }
        return false
    }
}

extension View {
    /// Makes the view a drop target for files and images, reporting hover state.
    func inputDropTarget(_ session: ToolSession, isTargeted: Binding<Bool>) -> some View {
        onDrop(of: [.fileURL, .image], isTargeted: isTargeted) { providers in
            session.handleDrop(providers)
        }
    }
}

// MARK: - Empty drop zone

struct DropZone: View {
    let session: ToolSession
    let isTargeted: Bool

    var body: some View {
        let isImage = session.tool.io.input == .image
        VStack(spacing: Space.lg) {
            EmptyState(symbol: isImage ? "photo.on.rectangle.angled" : "arrow.down.doc",
                       title: isTargeted ? "Release to open" : isImage ? "Drop an image here" : "Drop a file here, or paste text",
                       detail: session.tool.summary, samples: session.tool.samples, onOpen: { session.openFile() },
                       onPaste: { session.pasteFromClipboard() }, onSample: { session.useSample($0) })
            if let notice = session.inputNotice { InputNotice(text: notice).padding(.bottom, Space.lg) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }
}

/// Inline message for rejected drops; cleared by the next successful load or Clear.
struct InputNotice: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.callout)
            .foregroundStyle(Palette.warning)
            .padding(.horizontal, Space.md)
            .padding(.vertical, Space.sm)
            .background(Palette.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
            .frame(maxWidth: 420)
            .accessibilityLabel(text)
    }
}

// MARK: - File card

struct FileCard: View {
    let url: URL

    var body: some View {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .localizedTypeDescriptionKey])
        VStack(spacing: Space.lg) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().interpolation(.high).frame(width: 72, height: 72).accessibilityHidden(true)
            VStack(spacing: Space.xs) {
                Text(url.lastPathComponent).font(.headline).lineLimit(2).multilineTextAlignment(.center).textSelection(.enabled)
                Text([values?.localizedTypeDescription, values?.fileSize.map { ByteFormatter.string($0) }].compactMap { $0 }.joined(separator: " · "))
                    .font(.callout).foregroundStyle(Palette.subtle)
            }
            Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: { Label("Reveal in Finder", systemImage: "folder") }
        }
        .padding(Space.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Binary output

struct BinaryOutputCard: View {
    let data: Data
    let output: ToolOutput
    @Bindable var session: ToolSession
    let config: EditorConfig
    @State private var showHex = false

    private var fileName: String { output.suggestedFileName ?? "output.bin" }
    private var type: UTType? { UTType(filenameExtension: (fileName as NSString).pathExtension) }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.clear
                VStack(spacing: Space.lg) {
                    Image(nsImage: icon).resizable().interpolation(.high).frame(width: 64, height: 64).accessibilityHidden(true)
                    VStack(spacing: Space.xs) {
                        Text(fileName).font(.headline).lineLimit(2).multilineTextAlignment(.center).textSelection(.enabled)
                        Text([type?.localizedDescription ?? "Binary data", ByteFormatter.string(data.count)].joined(separator: " · "))
                            .font(.callout).foregroundStyle(Palette.subtle)
                    }
                    VStack(spacing: Space.sm) {
                        Button { session.saveOutput() } label: { Label("Save…", systemImage: "square.and.arrow.down") }
                            .buttonStyle(MainButtonStyle())
                        Button { Clipboard.copy(data.base64EncodedString()) } label: { Label("Copy as Base64", systemImage: "doc.on.doc") }
                            .buttonStyle(SecondButtonStyle())
                    }
                    .controlSize(.regular)
                    .fixedSize()
                }
                .padding(Space.xl)
            }
            .frame(maxHeight: showHex ? 230 : .infinity)
            VStack(spacing: 0) {
                DisclosureGroup(isExpanded: $showHex) {
                    CodeEditor(text: .constant(HexDump.dump(data.prefix(64 * 1024))), language: .hex, isEditable: false, config: config)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } label: {
                    Text(data.count > 64 * 1024 ? "Hex dump (first 64 KB)" : "Hex dump")
                        .font(.caption.weight(.medium)).foregroundStyle(Palette.subtle)
                }
                .padding(.horizontal, Space.md)
                .padding(.vertical, Space.sm)
                if showHex { Spacer(minLength: 0) }
            }
            .frame(maxHeight: showHex ? .infinity : nil, alignment: .top)
        }
    }

    var icon: NSImage {
        if let type { return NSWorkspace.shared.icon(for: type) }
        return NSWorkspace.shared.icon(for: .data)
    }
}

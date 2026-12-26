import SwiftUI
import AppKit
import BitlatheCore
import BitlatheUI

// MARK: - Model

/// Sort state: column index + direction.
struct CSVSort: Equatable, Sendable {
    var column: Int
    var ascending: Bool
}

enum CSVExportFormat { case csv, json }

/// Pure helpers for turning rows into CSV / JSON text.
enum CSVExport {
    static func csv(header: [String], rows: [[String]], delimiter: Character) -> String {
        CSV.write(header: header, rows: rows, delimiter: delimiter)
    }

    static func jsonString(_ s: String) -> String {
        guard let d = try? JSONEncoder().encode(s), let out = String(data: d, encoding: .utf8) else { return "\"\"" }
        return out
    }

    static func json(header: [String], kinds: [String], rows: [[String]]) -> String {
        let numeric = header.indices.map { $0 < kinds.count && ($0 < kinds.count ? (kinds[$0] == "integer" || kinds[$0] == "number") : false) }
        let objects = rows.map { row -> String in
            let fields = header.indices.map { c -> String in
                let v = c < row.count ? row[c] : ""
                let value: String
                if numeric[c], let number = JSONNumber.plain(v) {
                    value = number
                } else if numeric[c], v.isEmpty {
                    value = "null"
                } else {
                    value = jsonString(v)
                }
                return "    \(jsonString(header[c])): \(value)"
            }
            return "  {\n" + fields.joined(separator: ",\n") + "\n  }"
        }
        return "[\n" + objects.joined(separator: ",\n") + "\n]\n"
    }
}

@MainActor
@Observable
final class CSVTableModel {
    struct Loaded: Sendable {
        var table: CSV.Table
        var stats: [CSVViewerTool.ColumnStats]
    }

    private(set) var table: CSV.Table?
    private(set) var stats: [CSVViewerTool.ColumnStats] = []
    private(set) var tableID = UUID()
    private(set) var order: [Int] = []
    private(set) var orderID = UUID()
    private(set) var isWorking = false
    var sort: CSVSort? { didSet { if sort != oldValue { scheduleOrder(immediate: true) } } }
    var filter = "" { didSet { if filter != oldValue { scheduleOrder(immediate: false) } } }

    @ObservationIgnored private var parseTask: Task<Void, Never>?
    @ObservationIgnored private var orderTask: Task<Void, Never>?
    @ObservationIgnored private var orderGeneration = 0

    var kinds: [String] { stats.map(\.kind) }
    var header: [String] { table?.header ?? [] }
    var rowCount: Int { table?.rows.count ?? 0 }

    func load(text: String, delimiter: String, header: Bool, immediate: Bool) {
        parseTask?.cancel()
        guard !text.trimmed().isEmpty else {
            table = nil
            stats = []
            order = []
            orderID = UUID()
            tableID = UUID()
            isWorking = false
            return
        }
        parseTask = Task { [weak self] in
            if !immediate { try? await Task.sleep(for: .milliseconds(180)) }
            guard !Task.isCancelled else { return }
            self?.isWorking = true
            let result: Loaded? = await Task.detached(priority: .userInitiated) {
                var o = CSVViewerTool.Options()
                o.delimiter = delimiter
                o.header = header
                guard let t = try? CSVViewerTool.parse(text, options: o) else { return nil }
                return Loaded(table: t, stats: CSVViewerTool.stats(t))
            }.value
            guard !Task.isCancelled, let self else { return }
            self.isWorking = false
            guard let result else { return }
            if self.table?.header != result.table.header { self.sort = nil }
            self.table = result.table
            self.stats = result.stats
            self.tableID = UUID()
            self.scheduleOrder(immediate: true)
        }
    }

    func scheduleOrder(immediate: Bool) {
        orderTask?.cancel()
        guard let table else { return }
        orderGeneration += 1
        let gen = orderGeneration
        let filter = self.filter
        let sort = self.sort
        let kinds = self.kinds
        orderTask = Task { [weak self] in
            if !immediate { try? await Task.sleep(for: .milliseconds(150)) }
            guard !Task.isCancelled else { return }
            let result = await Task.detached(priority: .userInitiated) {
                Self.computeOrder(table: table, kinds: kinds, filter: filter, sort: sort)
            }.value
            guard !Task.isCancelled, let self, gen == self.orderGeneration else { return }
            self.order = result
            self.orderID = UUID()
        }
    }

    // MARK: Filtering & sorting (off the main actor)

    nonisolated static func computeOrder(table: CSV.Table, kinds: [String], filter: String, sort: CSVSort?) -> [Int] {
        var idx = Array(table.rows.indices)
        if let q = parseFilter(filter, header: table.header) {
            idx = idx.filter { i in
                let row = table.rows[i]
                if let col = q.column {
                    return col < row.count && contains(row[col], q.needle)
                }
                return row.contains { contains($0, q.needle) }
            }
        }
        if let sort, sort.column < table.header.count {
            let c = sort.column
            let asc = sort.ascending
            let kind = c < kinds.count ? kinds[c] : "text"
            func cell(_ i: Int) -> String { c < table.rows[i].count ? table.rows[i][c] : "" }
            if kind == "integer" || kind == "number" {
                let keys: [Double?] = table.rows.indices.map { Double(cell($0).replacingOccurrences(of: ",", with: "")) }
                idx.sort { a, b in
                    switch (keys[a], keys[b]) {
                    case let (x?, y?) where x == y:
                        // Two long ids can be one Double.
                        let o = JSONNumber.order(cell(a).replacingOccurrences(of: ",", with: ""), cell(b).replacingOccurrences(of: ",", with: "")) ?? .orderedSame
                        return o == .orderedSame ? a < b : (o == .orderedAscending) == asc
                    case let (x?, y?): return asc ? x < y : x > y
                    case (nil, nil): return a < b
                    case (nil, _): return false   // empties always last
                    case (_, nil): return true
                    }
                }
            } else {
                let keys: [String] = table.rows.indices.map { cell($0).lowercased() }
                idx.sort { a, b in
                    let x = keys[a], y = keys[b]
                    if x.isEmpty != y.isEmpty { return !x.isEmpty }
                    if x == y { return a < b }
                    return asc ? x < y : x > y
                }
            }
        }
        return idx
    }

    nonisolated static func contains(_ haystack: String, _ needle: String) -> Bool {
        haystack.range(of: needle, options: [.caseInsensitive, .literal]) != nil
    }

    /// `column:value` limits the match to a column (name matched case-insensitively, exact first, then prefix).
    nonisolated static func parseFilter(_ text: String, header: [String]) -> (column: Int?, needle: String)? {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        if let colon = t.firstIndex(of: ":") {
            let name = t[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = t[t.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if !name.isEmpty {
                let col = header.firstIndex { $0.lowercased() == name } ?? header.firstIndex { $0.lowercased().hasPrefix(name) }
                if let col {
                    return value.isEmpty ? nil : (col, value)
                }
            }
        }
        return (nil, t)
    }

    // MARK: Exporting

    func rows(at positions: [Int]) -> [[String]] {
        guard let table else { return [] }
        return positions.compactMap { $0 < order.count ? table.rows[order[$0]] : nil }
    }

    var visibleRows: [[String]] {
        guard let table else { return [] }
        return order.map { table.rows[$0] }
    }

    func text(for rows: [[String]], as format: CSVExportFormat) -> String {
        switch format {
        case .csv: CSVExport.csv(header: header, rows: rows, delimiter: table?.delimiter ?? ",")
        case .json: CSVExport.json(header: header, kinds: kinds, rows: rows)
        }
    }

    func column(_ c: Int) -> [String] {
        guard let table else { return [] }
        return order.map { c < table.rows[$0].count ? table.rows[$0][c] : "" }
    }
}

// MARK: - SwiftUI view

struct CSVTableView: View {
    @Bindable var session: ToolSession
    @State private var model = CSVTableModel()
    @State private var showStats = false
    @FocusState private var isFiltering: Bool

    private var source: [String] {
        [session.inputText, session.option("delimiter").stringValue, session.option("header").boolValue ? "1" : "0"]
    }

    var body: some View {
        ToolPage(session: session, style: style) { toolbar } result: { frame, _ in
            table.frame(maxWidth: frame.isWide ? .infinity : frame.column + Space.xl * 2)
        }
            .onAppear { reload(immediate: true) }
            .onChange(of: source) { _, _ in reload(immediate: false) }
    }

    private var style: ToolPageStyle {
        var s = ToolPageStyle()
        s.copyTitle = "Copy CSV"
        s.copy = { Clipboard.copy(model.text(for: model.visibleRows, as: .csv), toast: nil) }
        // The figures for a column stand beside the table and need the room.
        s.isWide = showStats || PageColumn.wantsWindow(session, source: session.inputText)
        return s
    }

    func reload(immediate: Bool) {
        model.load(text: session.inputText, delimiter: session.option("delimiter").stringValue,
                   header: session.option("header").boolValue, immediate: immediate)
    }

    // MARK: Table

    private var table: some View {
        HStack(spacing: 0) {
            CSVNSTable(model: model,
                       onSort: { model.sort = $0 },
                       onCopy: { Clipboard.copy($0, toast: $1) })
            if showStats {
                Rectangle().fill(Palette.edge).frame(width: 1)
                CSVStatsPanel(stats: model.stats, rowCount: model.rowCount)
                    .frame(width: Layout.inspectorIdeal)
            }
        }
        .padding(.horizontal, Space.xl - CSVNSTable.cellInset)
        .overlay {
            if model.isWorking {
                ProgressView().controlSize(.small).padding(Space.md)
                    .background(Palette.floating, in: RoundedRectangle(cornerRadius: Radius.medium))
            }
        }
    }

    // MARK: Toolbar

    var toolbar: some View {
        Group {
            // Beside the filter rather than in the header's facts: those come and go with the room, and the field would
            // lose the keyboard with them.
            Text(count).font(.callout.monospacedDigit()).foregroundStyle(Palette.subtle).fixedSize()
            HStack(spacing: Space.xs) {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.subtle).imageScale(.small).accessibilityHidden(true)
                TextField("", text: $model.filter)
                    .textFieldStyle(.plain)
                    .placeholder("Filter, or column:value", isShown: model.filter.isEmpty)
                    .font(.callout)
                    .focused($isFiltering)
                    .accessibilityLabel("Filter the rows")
                if !model.filter.isEmpty {
                    Button { model.filter = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(Palette.subtle)
                        .accessibilityLabel("Clear the filter")
                }
            }
            .padding(.horizontal, Space.sm)
            .fieldBox(hasFocus: isFiltering)
            .frame(width: Layout.sidebarMin)

            Button { showStats.toggle() } label: { Image(systemName: "chart.bar.doc.horizontal") }
                .buttonStyle(QuietButtonStyle(isOn: showStats))
                .help("Statistics for each column")
                .accessibilityLabel("Column statistics")
                .accessibilityAddTraits(showStats ? .isSelected : [])
            QuietMenu("Copy or export the rows you see", symbol: "square.and.arrow.up") {
                Button("Copy as JSON") { Clipboard.copy(model.text(for: model.visibleRows, as: .json)) }
                Divider()
                Button("Export as CSV…") { export(.csv) }
                Button("Export as JSON…") { export(.json) }
            }
        }
    }

    private var count: String {
        let total = model.rowCount
        return model.order.count == total ? "\(total.formatted()) row\(total == 1 ? "" : "s")" : "\(model.order.count.formatted()) of \(total.formatted()) rows"
    }

    func export(_ format: CSVExportFormat) {
        let text = model.text(for: model.visibleRows, as: format)
        let base = session.inputFileName.map { ($0 as NSString).deletingPathExtension } ?? "table"
        switch format {
        case .csv: FilePanels.save(Data(text.utf8), suggestedName: "\(base).csv", type: .commaSeparatedText)
        case .json: FilePanels.save(Data(text.utf8), suggestedName: "\(base).json", type: .json)
        }
    }
}

// MARK: - Stats panel

struct CSVStatsPanel: View {
    let stats: [CSVViewerTool.ColumnStats]
    let rowCount: Int

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Columns").font(.headline)
                Spacer()
                Text("\(stats.count) columns").font(.caption).foregroundStyle(Palette.subtle)
            }
            .padding(.horizontal, Space.md)
            .padding(.vertical, Space.sm)
            ScrollView {
                LazyVStack(spacing: Space.sm) {
                    ForEach(Array(stats.enumerated()), id: \.offset) { _, s in
                        StatCard(stats: s, rowCount: rowCount)
                    }
                }
                .padding(.horizontal, Space.md)
                .padding(.bottom, Space.md)
            }
        }
    }
}

private struct StatCard: View {
    let stats: CSVViewerTool.ColumnStats
    let rowCount: Int

    var tint: Color {
        switch stats.kind {
        case "integer", "number": Palette.hue(.blue)
        case "date": Palette.hue(.purple)
        case "boolean": Palette.hue(.orange)
        default: Palette.hue(.gray)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                Text(stats.name).font(.callout.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: Space.xs)
                Text(stats.kind)
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, Space.sm)
                    .padding(.vertical, Space.xxs)
                    .background(tint.opacity(0.15), in: Capsule())
                    .foregroundStyle(tint == Palette.hue(.gray) ? Palette.subtle : tint)
            }
            VStack(alignment: .leading, spacing: Space.xs) {
                ProgressView(value: Double(stats.nonEmpty), total: Double(max(rowCount, 1)))
                    .progressViewStyle(.linear)
                    .tint(tint)
                    .controlSize(.mini)
                HStack {
                    Text("\(stats.nonEmpty.formatted()) filled").foregroundStyle(Palette.subtle)
                    Spacer()
                    Text("\(stats.unique.formatted()) unique").foregroundStyle(Palette.subtle)
                }
                .font(.caption.monospacedDigit())
            }
            VStack(spacing: Space.xxs) {
                row("Min", stats.min)
                row("Max", stats.max)
                row("Mean", stats.mean)
                row("Sum", stats.sum)
            }
        }
        .padding(Space.md)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: Radius.medium, style: .continuous))
    }

    @ViewBuilder func row(_ label: String, _ value: String?) -> some View {
        if let value {
            HStack(alignment: .firstTextBaseline) {
                Text(label).font(.caption).foregroundStyle(Palette.subtle)
                Spacer(minLength: Space.sm)
                Text(value).font(Typography.captionMono).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            }
        }
    }
}

// MARK: - AppKit table

private final class CSVHeaderView: NSTableHeaderView {
    var menuProvider: ((Int) -> NSMenu?)?
    override func menu(for event: NSEvent) -> NSMenu? {
        let col = column(at: convert(event.locationInWindow, from: nil))
        return col >= 0 ? menuProvider?(col) : nil
    }
    /// The titles and their lines, on the page itself: the system's own header has a grey band behind it in dark mode, which
    /// would end right at the first letter.
    override func draw(_ dirtyRect: NSRect) {
        guard let table = tableView else { return }
        NSColor(Palette.edge).setFill()
        CSVNSTable.withinText(bounds) { NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill() }
        let sorted = table.sortDescriptors.first
        for (i, column) in table.tableColumns.enumerated() {
            let box = headerRect(ofColumn: i)
            guard box.intersects(dirtyRect) else { continue }
            NSColor(Palette.edge).setFill()
            NSRect(x: box.maxX - 1, y: box.minY + Space.xs, width: 1, height: box.height - Space.sm).fill()
            // Left to itself the cell puts its words at the top.
            let text = column.headerCell.attributedStringValue.size().height.rounded(.up)
            var words = NSRect(x: box.minX, y: box.minY + ((box.height - text) / 2).rounded(), width: box.width, height: text)
            let isSorted = sorted?.key != nil && column.sortDescriptorPrototype?.key == sorted?.key
            if isSorted { words.size.width = column.headerCell.sortIndicatorRect(forBounds: box).minX - box.minX }
            column.headerCell.drawInterior(withFrame: words, in: self)
            if let sorted, isSorted {
                column.headerCell.drawSortIndicator(withFrame: box, in: self, ascending: sorted.ascending, priority: 0)
            }
        }
    }
}

private final class CSVRowView: NSTableRowView {
    override func drawSeparator(in dirtyRect: NSRect) {
        CSVNSTable.withinText(bounds) { super.drawSeparator(in: dirtyRect) }
    }
}

private final class CSVNSTableView: NSTableView {
    var menuProvider: (() -> NSMenu?)?
    var copyHandler: (() -> Void)?
    override func menu(for event: NSEvent) -> NSMenu? {
        let r = row(at: convert(event.locationInWindow, from: nil))
        guard r >= 0 else { return nil }
        if !selectedRowIndexes.contains(r) { selectRowIndexes([r], byExtendingSelection: false) }
        return menuProvider?()
    }
    @objc func copy(_ sender: Any?) { copyHandler?() }
    /// The rows draw the lines between them; there are none down the empty part of the table.
    override func drawGrid(inClipRect clipRect: NSRect) {}
}

private final class CSVCellView: NSTableCellView {
    let label = NSTextField(labelWithString: "")
    override init(frame: NSRect) {
        super.init(frame: frame)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.lineBreakMode = .byTruncatingTail
        label.cell?.usesSingleLineMode = true
        addSubview(label)
        textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Space.xxs),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Space.xxs),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
}

struct CSVNSTable: NSViewRepresentable {
    let model: CSVTableModel
    var showsRowNumbers = true
    /// From the edge of the table to the text of its first column.
    static let cellInset = Space.sm
    /// Lines start and end where the text does, under the title above the table; only a chosen row is wider.
    fileprivate static func withinText(_ bounds: NSRect, draw: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: bounds.insetBy(dx: cellInset, dy: 0)).addClip()
        draw()
        NSGraphicsContext.restoreGraphicsState()
    }
    let onSort: (CSVSort?) -> Void
    let onCopy: (String, String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let tv = CSVNSTableView()
        let header = CSVHeaderView()
        tv.headerView = header
        tv.style = .fullWidth
        // On the result card's own colour, with hairlines rather than stripes.
        tv.backgroundColor = .clear
        tv.usesAlternatingRowBackgroundColors = false
        tv.gridStyleMask = .solidHorizontalGridLineMask
        tv.gridColor = NSColor(Palette.edge)
        tv.allowsMultipleSelection = true
        tv.allowsColumnReordering = true
        tv.allowsColumnResizing = true
        // Columns are as wide as what is in them: stretching the last would carry its numbers off to the far edge.
        tv.columnAutoresizingStyle = .noColumnAutoresizing
        tv.rowHeight = Space.xl - Space.xxs
        tv.intercellSpacing = NSSize(width: Space.md, height: 0)
        tv.dataSource = context.coordinator
        tv.delegate = context.coordinator
        tv.menuProvider = { [weak c = context.coordinator] in c?.rowMenu() }
        tv.copyHandler = { [weak c = context.coordinator] in c?.copySelection() }
        header.menuProvider = { [weak c = context.coordinator] in c?.headerMenu(column: $0) }
        context.coordinator.tableView = tv
        let scroll = NSScrollView()
        scroll.documentView = tv
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.contentView.postsBoundsChangedNotifications = true
        context.coordinator.watch(scroll)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator
        c.model = model
        c.showsRowNumbers = showsRowNumbers
        c.onSort = onSort
        c.onCopy = onCopy
        c.sync()
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var model: CSVTableModel?
        var showsRowNumbers = true
        var onSort: ((CSVSort?) -> Void)?
        var onCopy: ((String, String) -> Void)?
        fileprivate weak var tableView: CSVNSTableView?
        private var shownTableID: UUID?
        private var shownOrderID: UUID?
        private var suppressSort = false
        private var menuColumn = 0

        private var watching: [NSObjectProtocol] = []
        private let more = NSButton()

        /// Columns past the edge fade out there, and an arrow over them leads on. Without that, a table that happens to end
        /// between two columns looks whole.
        func watch(_ scroll: NSScrollView) {
            more.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)
            more.isBordered = false
            more.contentTintColor = .secondaryLabelColor
            more.toolTip = "More columns"
            more.setAccessibilityLabel("Show more columns")
            more.target = self
            more.action = #selector(showMore)
            more.isHidden = true
            scroll.addSubview(more)
            scroll.postsFrameChangedNotifications = true
            tableView?.postsFrameChangedNotifications = true
            for (name, object) in [(NSView.boundsDidChangeNotification, scroll.contentView), (NSView.frameDidChangeNotification, scroll), (NSView.frameDidChangeNotification, tableView)] as [(Notification.Name, NSView?)] {
                watching.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { [weak self, weak scroll] _ in
                    MainActor.assumeIsolated { if let self, let scroll { self.fadeEdges(of: scroll) } }
                })
            }
        }

        @objc private func showMore() {
            guard let tv = tableView, let clip = tv.enclosingScrollView?.contentView else { return }
            // The first column that is not whole becomes the first one there is.
            let next = (0..<tv.numberOfColumns).first { tv.rect(ofColumn: $0).maxX > clip.bounds.maxX + 1 } ?? tv.numberOfColumns - 1
            let x = min(tv.rect(ofColumn: max(next, 0)).minX, tv.frame.width - clip.bounds.width)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = Motion.animation() == nil ? 0 : Motion.normal
                clip.animator().setBoundsOrigin(NSPoint(x: max(x, 0), y: clip.bounds.minY))
            }
            tv.enclosingScrollView?.reflectScrolledClipView(clip)
        }

        private func fadeEdges(of scroll: NSScrollView) {
            guard let tv = tableView, scroll.bounds.width > 0 else { return }
            let seen = scroll.contentView.bounds, last = tv.numberOfColumns > 0 ? tv.rect(ofColumn: tv.numberOfColumns - 1).maxX : 0
            let before = seen.minX > 1, after = last - seen.maxX > Space.md
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            let header = tv.headerView?.superview, side = header?.frame.height ?? Layout.iconButton
            more.isHidden = !after
            more.frame = NSRect(x: scroll.bounds.maxX - side, y: header?.frame.minY ?? 0, width: side, height: side)
            let part = NSNumber(value: Double(min(Space.xxl * 2 / seen.width, 0.4))), rest = NSNumber(value: 1 - part.doubleValue)
            for clip in [scroll.contentView, header].compactMap({ $0 }) {
                guard before || after else { clip.layer?.mask = nil; continue }
                clip.wantsLayer = true
                let fade = clip.layer?.mask as? CAGradientLayer ?? CAGradientLayer()
                fade.startPoint = CGPoint(x: 0, y: 0.5)
                fade.endPoint = CGPoint(x: 1, y: 0.5)
                fade.colors = [NSColor.clear, .black, .black, .clear].map(\.cgColor)
                fade.locations = [0, before ? part : 0, after ? rest : 1, 1]
                fade.frame = clip.bounds
                clip.layer?.mask = fade
            }
        }

        static let rowNumberID = NSUserInterfaceItemIdentifier("#")
        func isNumeric(_ c: Int) -> Bool {
            guard let k = model?.kinds, c < k.count else { return false }
            return k[c] == "integer" || k[c] == "number"
        }

        func sync() {
            guard let tv = tableView, let model else { return }
            if shownTableID != model.tableID {
                shownTableID = model.tableID
                rebuildColumns(tv, model)
            }
            if shownOrderID != model.orderID {
                shownOrderID = model.orderID
                tv.reloadData()
            }
            // Reflect model sort (e.g. reset on new data) in the header indicator.
            let want = model.sort
            let have = tv.sortDescriptors.first.flatMap { d in d.key.flatMap { Int($0.dropFirst()) }.map { CSVSort(column: $0, ascending: d.ascending) } }
            if want != have {
                suppressSort = true
                tv.sortDescriptors = want.map { [NSSortDescriptor(key: "c\($0.column)", ascending: $0.ascending)] } ?? []
                suppressSort = false
            }
        }

        func rebuildColumns(_ tv: NSTableView, _ model: CSVTableModel) {
            suppressSort = true
            tv.sortDescriptors = []
            for col in tv.tableColumns { tv.removeTableColumn(col) }
            defer { suppressSort = false }
            guard let table = model.table else { return }
            let rn = NSTableColumn(identifier: Self.rowNumberID)
            rn.title = "#"
            rn.width = 44
            rn.minWidth = 36
            rn.maxWidth = 90
            rn.headerCell.alignment = .left
            if showsRowNumbers { tv.addTableColumn(rn) }
            let sample = table.rows.prefix(300)
            for (c, name) in table.header.enumerated() {
                let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("c\(c)"))
                col.title = name
                col.sortDescriptorPrototype = NSSortDescriptor(key: "c\(c)", ascending: true)
                // Measure with the fonts the cells and header actually use.
                let cellFont: NSFont = isNumeric(c) ? .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular) : .systemFont(ofSize: NSFont.systemFontSize)
                let headerFont = NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
                let longestCell = sample.reduce(CGFloat(0)) { acc, row in
                    guard c < row.count else { return acc }
                    return max(acc, (row[c] as NSString).size(withAttributes: [.font: cellFont]).width)
                }
                let headerWidth = (name as NSString).size(withAttributes: [.font: headerFont]).width + Space.xl   // room for the sort arrow
                col.width = min(max(max(longestCell, headerWidth) + Space.lg, 72), 360)
                col.minWidth = 48
                col.maxWidth = 1200
                col.headerCell.alignment = isNumeric(c) ? .right : .left
                if c < model.stats.count { col.headerToolTip = CSVViewerTool.describe(model.stats[c]) }
                tv.addTableColumn(col)
            }
        }

        // MARK: Data source

        func numberOfRows(in tableView: NSTableView) -> Int { model?.order.count ?? 0 }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { CSVRowView() }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let model, let table = model.table, let tableColumn, row < model.order.count else { return nil }
            let id = tableColumn.identifier
            let reuse = NSUserInterfaceItemIdentifier("cell")
            let cell = (tableView.makeView(withIdentifier: reuse, owner: nil) as? CSVCellView) ?? {
                let v = CSVCellView(frame: .zero)
                v.identifier = reuse
                return v
            }()
            let source = model.order[row]
            let label = cell.label
            let small = NSFont.systemFontSize - 1
            if id == Self.rowNumberID {
                label.stringValue = String(source + 1)
                label.font = .monospacedDigitSystemFont(ofSize: small - 1, weight: .regular)
                label.textColor = NSColor(Palette.subtle)
                // At the left edge, where the title above starts and the lines between the rows do.
                label.alignment = .left
                return cell
            }
            guard let c = Int(id.rawValue.dropFirst()), source < table.rows.count else { return cell }
            let value = c < table.rows[source].count ? table.rows[source][c] : ""
            if value.isEmpty {
                label.stringValue = ""
            } else {
                label.stringValue = value
                label.textColor = Palette.nsText
            }
            if isNumeric(c) {
                label.font = .monospacedSystemFont(ofSize: small, weight: .regular)
                label.alignment = .right
            } else {
                label.font = .systemFont(ofSize: small)
                label.alignment = .left
            }
            return cell
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard !suppressSort else { return }
            guard let d = tableView.sortDescriptors.first, let key = d.key, let c = Int(key.dropFirst()) else {
                onSort?(nil)
                return
            }
            onSort?(CSVSort(column: c, ascending: d.ascending))
        }

        // MARK: Menus & copy

        var selectedPositions: [Int] { tableView.map { Array($0.selectedRowIndexes) } ?? [] }

        func rowMenu() -> NSMenu {
            let n = selectedPositions.count
            let menu = NSMenu()
            menu.addItem(item(n > 1 ? "Copy \(n) rows as CSV" : "Copy row as CSV", #selector(copyRowsCSV)))
            menu.addItem(item(n > 1 ? "Copy \(n) rows as JSON" : "Copy row as JSON", #selector(copyRowsJSON)))
            return menu
        }

        func headerMenu(column: Int) -> NSMenu? {
            guard let tv = tableView, column < tv.tableColumns.count else { return nil }
            let id = tv.tableColumns[column].identifier
            guard id != Self.rowNumberID, let c = Int(id.rawValue.dropFirst()) else { return nil }
            menuColumn = c
            let menu = NSMenu()
            menu.addItem(item("Copy column", #selector(copyColumn)))
            return menu
        }

        func item(_ title: String, _ action: Selector) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
            i.target = self
            return i
        }

        func copySelection() { copyRows(.csv) }

        @objc func copyRowsCSV() { copyRows(.csv) }
        @objc func copyRowsJSON() { copyRows(.json) }

        func copyRows(_ format: CSVExportFormat) {
            guard let model else { return }
            let rows = model.rows(at: selectedPositions)
            guard !rows.isEmpty else { return }
            onCopy?(model.text(for: rows, as: format), rows.count == 1 ? "Copied row" : "Copied \(rows.count) rows")
        }

        @objc func copyColumn() {
            guard let model else { return }
            let values = model.column(menuColumn)
            onCopy?(values.joined(separator: "\n"), "Copied \(values.count) values")
        }
    }
}

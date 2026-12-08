import AppKit
import MboxCore
import SwiftUI

/// The one-line message list as an AppKit table: it only builds the rows on screen and reloads in a few ms,
/// where SwiftUI's `Table` built state for every row (up to 175 ms on 21k rows when a search cleared).
/// Cells are the same SwiftUI views as before, hosted per visible cell.
struct MessageTable: NSViewRepresentable {
    @Environment(AppModel.self) var model
    @AppStorage(TextSize.key) private var textStep = 0

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let table = KeyTable()
        table.style = .inset
        table.rowHeight = 24
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = true
        table.allowsColumnReordering = true
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        for c in Coordinator.columns {
            let col = NSTableColumn(identifier: .init(c.id))
            col.title = c.title
            col.minWidth = c.min
            col.width = c.ideal
            if let max = c.max { col.maxWidth = max }
            if c.sort != nil { col.sortDescriptorPrototype = NSSortDescriptor(key: c.id, ascending: c.id != "date") }
            table.addTableColumn(col)
        }
        table.autosaveName = "MessageTable"
        table.autosaveTableColumns = true
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.menu = context.coordinator.menu
        context.coordinator.table = table
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let height = (24 * TextSize.scale(textStep)).rounded()
        if let table = context.coordinator.table, table.rowHeight != height {
            table.rowHeight = height
            table.reloadData()   // cells pick up the new text size
        }
        context.coordinator.table?.applyTheme(stripes: true)
        context.coordinator.update(model)
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
        struct Column {
            let id, title: String
            let min, ideal: CGFloat
            var max: CGFloat? = nil
            var sort: ((SortOrder) -> KeyPathComparator<MessageMeta>)? = nil
        }
        static let columns = [
            Column(id: "from", title: String(localized: "From"), min: 100, ideal: 190, sort: { KeyPathComparator(\MessageMeta.sender, order: $0) }),
            Column(id: "subject", title: String(localized: "Subject"), min: 150, ideal: 480, sort: { KeyPathComparator(\MessageMeta.subject, order: $0) }),
            Column(id: "labels", title: String(localized: "Labels"), min: 60, ideal: 150),
            Column(id: "date", title: String(localized: "Date"), min: 70, ideal: 90, max: 140, sort: { KeyPathComparator(\MessageMeta.sortDate, order: $0) }),
        ]

        weak var table: NSTableView?
        weak var model: AppModel?
        let menu = NSMenu()
        private var rows: [MessageMeta] = []
        private var version = -1, grouped = false
        private var syncing = false   // true while the table's selection is set from the model

        override init() {
            super.init()
            menu.delegate = self
        }

        func update(_ model: AppModel) {
            self.model = model
            guard let table else { return }
            syncing = true
            defer { syncing = false }
            if model.rowsVersion != version || model.groupThreads != grouped || model.filtered.count != rows.count {
                version = model.rowsVersion
                grouped = model.groupThreads
                rows = model.filtered
                table.reloadData()
            }
            let wanted = sortDescriptors(model.sortOrder)
            if table.sortDescriptors != wanted { table.sortDescriptors = wanted }
            if selectedIDs() != model.selection {
                let index = Dictionary(uniqueKeysWithValues: rows.enumerated().map { ($1.id, $0) })
                let picked = IndexSet(model.selection.compactMap { index[$0] })
                table.selectRowIndexes(picked, byExtendingSelection: false)
                // Selection set from outside (Quick Find, a link): bring the row into view.
                if let first = picked.first { table.scrollRowToVisible(first) }
            }
            if let id = model.listReveal, let row = rows.firstIndex(where: { $0.id == id }) {
                center(row, in: table)   // opened from Quick Find: in the middle, clear of the header (S-134)
                DispatchQueue.main.async { model.listReveal = nil }   // not during the view update
            }
        }

        private func center(_ row: Int, in table: NSTableView) {
            guard let clip = table.enclosingScrollView?.contentView else { return }
            let visible = clip.bounds.height - clip.contentInsets.top - clip.contentInsets.bottom
            let y = table.rect(ofRow: row).midY - visible / 2 - clip.contentInsets.top
            let top = -clip.contentInsets.top, bottom = max(top, table.bounds.height - clip.bounds.height + clip.contentInsets.bottom)
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: min(max(y, top), bottom)))
            table.enclosingScrollView?.reflectScrolledClipView(clip)
        }

        private func selectedIDs() -> Set<Int> {
            Set(table?.selectedRowIndexes.compactMap { $0 < rows.count ? rows[$0].id : nil } ?? [])
        }

        private func sortDescriptors(_ order: [KeyPathComparator<MessageMeta>]) -> [NSSortDescriptor] {
            guard let first = order.first,
                  let c = Self.columns.first(where: { $0.sort?(first.order) == first }) else { return [] }
            return [NSSortDescriptor(key: c.id, ascending: first.order == .forward)]
        }

        // MARK: data

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let id = tableColumn?.identifier, row < rows.count, let model else { return nil }
            let cell = tableView.makeView(withIdentifier: id, owner: nil) as? HostCell ?? HostCell(id)
            let m = rows[row]
            switch id.rawValue {
            case "from": cell.show(FromCell(m: m))
            case "subject": cell.show(SubjectCell(m: m, threadCount: grouped ? model.threadCount(m) : 1))
            case "labels": cell.show(LabelChips(labels: m.labels))
            default: cell.show(DateCell(date: m.date))
            }
            return cell
        }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { ThemedRowView() }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !syncing, let model else { return }
            let ids = selectedIDs()
            if ids != model.selection { model.selection = ids }
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard !syncing, let model, let d = tableView.sortDescriptors.first,
                  let sort = Self.columns.first(where: { $0.id == d.key })?.sort else { return }
            let order = [sort(d.ascending ? .forward : .reverse)]
            if model.sortOrder != order { model.sortOrder = order }
        }

        // MARK: right-click menu

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let table, let model, table.clickedRow >= 0, table.clickedRow < rows.count else { return }
            // The clicked row, or the whole selection when the click is inside it (as in Finder and Mail).
            let ids = table.selectedRowIndexes.contains(table.clickedRow) ? selectedIDs() : [rows[table.clickedRow].id]
            for item in MessageMenu.items(model, ids) {
                switch item {
                case .divider: menu.addItem(.separator())
                case let .button(title, enabled, action):
                    let i = ActionItem(title: title, action: action)
                    i.isEnabled = enabled
                    menu.addItem(i)
                }
            }
        }
    }
}

/// Table that previews the selection on Space, as Finder and Mail do (the table would take the key otherwise).
private final class KeyTable: NSTableView {
    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == " ", let c = delegate as? MessageTable.Coordinator { c.model?.quickLook(); return }
        super.keyDown(with: event)
    }

    override func validateProposedFirstResponder(_ responder: NSResponder, for event: NSEvent?) -> Bool { true }
}

/// A table cell showing a SwiftUI view; reused as rows scroll.
private final class HostCell: NSTableCellView {
    private let host = NSHostingView(rootView: AnyView(EmptyView()))

    init(_ id: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        identifier = id
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        addSubview(host)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ v: some View) {
        host.frame = bounds
        host.rootView = AnyView(v.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).scaledFont(.body))
    }
}

/// Menu item that runs a closure.
private final class ActionItem: NSMenuItem {
    private let run: () -> Void

    init(title: String, action: @escaping () -> Void) {
        run = action
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError() }

    @objc private func fire() { run() }
}

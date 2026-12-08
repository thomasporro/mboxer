import Charts
import MboxCore
import SwiftUI

/// People page (S-075): everyone in the mailbox, sortable, in the list pane.
struct PeopleTable: View {
    @Environment(AppModel.self) var model

    var body: some View {
        PeopleList()
            .safeAreaInset(edge: .top, spacing: 0) {
                HStack {
                    Text("People").scaledFont(.headline)
                    Spacer()
                    Text("\(model.people.persons.count.formatted()) people").scaledFont(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, Space.md)
                .padding(.vertical, Space.sm)
                .background(Palette.pane)
            }
            .paneCard()
    }
}

/// The people as an AppKit outline with plain text cells (S-090): SwiftUI's `Table` stalled up to 350 ms while
/// scrolling and re-sorted on every selection change. Rows are sorted once per column click, from `People.sorted`;
/// a person with several addresses opens to one row per address (S-102).
private struct PeopleList: NSViewRepresentable {
    @Environment(AppModel.self) var model
    @AppStorage(TextSize.key) private var textStep = 0

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let table = NSOutlineView()
        table.style = .inset
        table.usesAlternatingRowBackgroundColors = true
        table.allowsColumnReordering = true
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        for c in Coordinator.columns {
            let col = NSTableColumn(identifier: .init(c.sort.rawValue))
            col.title = c.title
            col.minWidth = c.number ? 44 : 80    // grid: ok
            col.width = c.number ? 84 : 140      // grid: ok (header and sort arrow fit)
            col.sortDescriptorPrototype = NSSortDescriptor(key: c.sort.rawValue, ascending: !c.number && c.sort != .last)
            table.addTableColumn(col)
        }
        table.outlineTableColumn = table.tableColumns.first
        table.indentationPerLevel = Space.lg
        table.autosaveName = "PeopleTable"
        table.autosaveTableColumns = true
        table.sortDescriptors = [NSSortDescriptor(key: People.Sort.messages.rawValue, ascending: false)]
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.showMessages)
        table.allowsMultipleSelection = true   // select several, then Merge People (the keyboard way to merge)
        table.registerForDraggedTypes([Coordinator.dragType])
        table.setDraggingSourceOperationMask(.move, forLocal: true)
        let menu = NSMenu()
        menu.addItem(withTitle: String(localized: "Show Messages"), action: #selector(Coordinator.showMessages), keyEquivalent: "").target = context.coordinator
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Split into Own Person"), action: #selector(Coordinator.split), keyEquivalent: "").target = context.coordinator
        menu.addItem(withTitle: String(localized: "Merge People"), action: #selector(Coordinator.merge), keyEquivalent: "").target = context.coordinator
        table.menu = menu
        context.coordinator.table = table
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true   // six columns don't fit a narrow list pane
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.table?.applyTheme(stripes: false)
        context.coordinator.update(model, scale: TextSize.scale(textStep))
    }

    @MainActor
    final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuItemValidation {
        static let dragType = NSPasteboard.PasteboardType("local.mboxer.person")

        /// An outline item: AppKit tracks rows by object identity.
        final class Node {
            let person: Person
            let addresses: [Node]
            init(_ p: Person) { person = p; addresses = p.addresses.map(Node.init) }
        }

        struct Column { let sort: People.Sort, title: String; var number = false }
        static let columns = [
            Column(sort: .name, title: String(localized: "Name")), Column(sort: .messages, title: String(localized: "Messages"), number: true),   // the count stays in view
            Column(sort: .address, title: String(localized: "Address")), Column(sort: .sent, title: String(localized: "From Them"), number: true),
            Column(sort: .received, title: String(localized: "To Them"), number: true), Column(sort: .last, title: String(localized: "Last Message")),
        ]

        weak var table: NSOutlineView?
        weak var model: AppModel?
        private var rows: [Node] = []
        private var shown: [Person] = []   // the `People.persons` the rows were sorted from
        private var font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        private var syncing = false

        func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? { ThemedRowView() }

        func update(_ model: AppModel, scale: CGFloat) {
            self.model = model
            guard let table else { return }
            syncing = true
            defer { syncing = false }
            let height = (24 * scale).rounded()   // grid: ok (row height of the message table)
            if model.people.persons != shown || table.rowHeight != height {
                shown = model.people.persons
                font = .systemFont(ofSize: (TextSize.points(.body) * scale).rounded())
                table.rowHeight = height
                resort()
            }
            selectFromModel()
        }

        private func resort() {
            let d = table?.sortDescriptors.first
            let sort = d.flatMap { People.Sort(rawValue: $0.key ?? "") }
            rows = (sort.flatMap { model?.people.sorted(by: $0, ascending: d?.ascending ?? true) } ?? shown).map(Node.init)
            table?.reloadData()
            syncing = true
            defer { syncing = false }
            selectFromModel()
        }

        private func selectFromModel() {
            guard let table else { return }
            let id = model?.selectedPerson
            if (table.item(atRow: table.selectedRow) as? Node)?.person.id == id { return }
            var found: Node?
            for n in rows {
                if n.person.id == id { found = n; break }
                if let a = n.addresses.first(where: { $0.person.id == id }) { table.expandItem(n); found = a; break }
            }
            let i = found.map { table.row(forItem: $0) } ?? -1
            if i >= 0 {
                table.selectRowIndexes([i], byExtendingSelection: false)
                table.scrollRowToVisible(i)
            } else {
                table.deselectAll(nil)
            }
        }

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            (item as? Node)?.addresses.count ?? rows.count
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            (item as? Node)?.addresses[index] ?? rows[index]
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool { !((item as? Node)?.addresses.isEmpty ?? true) }

        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            guard let id = tableColumn?.identifier, let node = item as? Node, let sort = People.Sort(rawValue: id.rawValue) else { return nil }
            let cell = outlineView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView ?? Self.cell(id)
            let p = node.person, text: String, isMe = p.id == model?.people.me   // pinned first by `People.sorted` (S-146)
            switch sort {
            case .name: text = isMe ? String(localized: "Me") : p.name.isEmpty ? p.address : p.name
            case .address: text = p.addresses.isEmpty ? p.address : "\(p.addresses.count) addresses"
            case .messages: text = p.messages.formatted()
            case .sent: text = p.sent.formatted()
            case .received: text = p.received.formatted()
            case .last: text = p.last.map { Fmt.medium.string(from: $0) } ?? "—"
            }
            let number = Self.columns.first { $0.sort == sort }?.number == true
            cell.textField?.stringValue = text
            cell.textField?.toolTip = sort == .name || sort == .address ? (isMe && sort == .name ? p.name : text) : nil
            cell.textField?.alignment = number ? .right : .natural
            cell.textField?.font = number ? .monospacedDigitSystemFont(ofSize: font.pointSize, weight: .regular)
                : isMe && sort == .name ? .systemFont(ofSize: font.pointSize, weight: .semibold) : font
            return cell
        }

        private static func cell(_ id: NSUserInterfaceItemIdentifier) -> NSTableCellView {
            let cell = NSTableCellView()
            cell.identifier = id
            let field = NSTextField(labelWithString: "")
            field.lineBreakMode = .byTruncatingTail
            field.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(field)
            cell.textField = field
            NSLayoutConstraint.activate([
                field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: Space.xs),
                field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -Space.xs),
                field.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }

        func outlineViewSelectionDidChange(_ notification: Notification) {
            guard !syncing, let model, let table else { return }
            let id = (table.item(atRow: table.selectedRow) as? Node)?.person.id
            if model.selectedPerson != id { model.selectedPerson = id }
        }

        func outlineView(_ outlineView: NSOutlineView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) { resort() }

        // MARK: hand fixes (S-103)

        /// The right-clicked row, or the selection when the click is inside it.
        private var menuNodes: [Node] {
            guard let table else { return [] }
            let r = table.clickedRow
            let rows = r < 0 || table.selectedRowIndexes.contains(r) ? table.selectedRowIndexes : IndexSet(integer: r)
            return rows.compactMap { table.item(atRow: $0) as? Node }
        }

        func validateMenuItem(_ item: NSMenuItem) -> Bool {
            let nodes = menuNodes
            switch item.action {
            case #selector(split): return nodes.count == 1 && table?.parent(forItem: nodes[0]) != nil
            case #selector(merge):
                item.title = nodes.count > 1 ? String(localized: "Merge \(nodes.count) People") : String(localized: "Merge People")
                return nodes.count > 1
            default: return true
            }
        }

        @objc func split() {
            guard let node = menuNodes.first else { return }
            model?.splitPerson(node.person.address, undo: table?.undoManager)
        }

        /// Into the selected person with the most messages.
        @objc func merge() {
            let people = menuNodes.map(\.person)
            guard let target = people.max(by: { $0.messages < $1.messages }) else { return }
            model?.mergePeople(people, into: target, undo: table?.undoManager)
        }

        func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
            guard let node = item as? Node else { return nil }
            let p = NSPasteboardItem()
            p.setString(node.person.id, forType: Self.dragType)
            return p
        }

        /// A drop lands on a person (a row's own person, when dropped on one of its addresses).
        func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?,
                         proposedChildIndex index: Int) -> NSDragOperation {
            guard info.draggingSource as? NSOutlineView === outlineView, var target = item as? Node else { return [] }
            if let parent = outlineView.parent(forItem: target) as? Node { target = parent }
            let ids = Set(target.addresses.map(\.person.id) + [target.person.id])
            guard !dragged(info).contains(where: ids.contains) else { return [] }
            outlineView.setDropItem(target, dropChildIndex: NSOutlineViewDropOnItemIndex)
            return .move
        }

        func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
            guard let target = item as? Node, let model else { return false }
            model.mergePeople(dragged(info).compactMap(model.people.find), into: target.person, undo: outlineView.undoManager)
            return true
        }

        private func dragged(_ info: NSDraggingInfo) -> [String] {
            info.draggingPasteboard.pasteboardItems?.compactMap { $0.string(forType: Self.dragType) } ?? []
        }

        /// Double-click, or Show Messages in the right-click menu, on the clicked row.
        @objc func showMessages() {
            guard let table, let model else { return }
            let row = table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
            if let node = table.item(atRow: row) as? Node { model.showMessages(of: node.person) }
        }
    }
}

/// The selected person in the reader pane: counts, a bar per year, and Show Messages.
struct PersonDetail: View {
    @Environment(AppModel.self) var model

    var body: some View {
        if let id = model.selectedPerson, let p = model.people.find(id) {
            let years = p.perYear.keys.sorted()
            VStack(alignment: .leading, spacing: Space.lg) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(p.name.isEmpty ? p.address : p.name).scaledFont(.title2, weight: .bold).textSelection(.enabled)
                    if p.addresses.isEmpty {
                        Text(p.address).foregroundStyle(.secondary).textSelection(.enabled)
                    } else {
                        ForEach(p.addresses) { a in
                            Text("\(a.address)  \(a.messages.formatted())").foregroundStyle(.secondary).monospacedDigit().textSelection(.enabled)
                        }
                    }
                }
                Text("\(p.messages.formatted()) messages · \(p.sent.formatted()) from them · \(p.received.formatted()) to them")
                Chart(years, id: \.self) { y in
                    BarMark(x: .value("Year", String(y)), y: .value("Messages", p.perYear[y] ?? 0))
                        .accessibilityLabel(String(y))
                        .accessibilityValue("\(p.perYear[y] ?? 0) messages")
                }
                .chartYAxis { AxisMarks(position: .leading) }
                .frame(maxWidth: 560, minHeight: 160, maxHeight: 220)
                Button("Show Messages") {   // the person selected now: Return could fire a button drawn for the one before
                    if let id = model.selectedPerson, let now = model.people.find(id) { model.showMessages(of: now) }
                }
                    .keyboardShortcut(.defaultAction)
                    .help(p.addresses.isEmpty ? "Search all mail for messages from or to \(p.address)"
                                              : "Search all mail for messages from or to any of these addresses")
                Spacer(minLength: 0)
            }
            .padding(Space.margin)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            ContentUnavailableView("No Person Selected", systemImage: "person.2")
        }
    }
}

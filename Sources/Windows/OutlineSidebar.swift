import AppKit

// The outline: a sidebar with the headings of the document. A click goes to one;
// the heading the reader is at is selected as the page scrolls.
@MainActor
final class OutlineSidebarController: NSViewController {

    /// Called with the index of a heading that was clicked.
    var onSelect: ((Int) -> Void)?

    private let outlineView = NSOutlineView()
    private let scrollView = NSScrollView()
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")
    private var headings: [OutlineHeading] = []
    private var items: [OutlineItem] = []
    private var roots: [OutlineItem] = []

    override func loadView() {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("heading"))
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column
        outlineView.headerView = nil
        outlineView.style = .sourceList
        outlineView.rowSizeStyle = .small
        outlineView.indentationPerLevel = 12
        outlineView.autoresizesOutlineColumn = false
        outlineView.allowsEmptySelection = true
        // The keyboard stays with the document: space scrolls, < > step through
        // the history.
        outlineView.refusesFirstResponder = true
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.target = self
        outlineView.action = #selector(rowClicked)
        outlineView.setAccessibilityLabel("Outline")

        scrollView.documentView = outlineView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true

        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.isHidden = true

        let container = NSView()
        for v in [scrollView, emptyLabel] {
            v.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(v)
        }
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: container.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            emptyLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
        ])
        view = container
    }

    /// `emptyText` is shown if there are no headings.
    func show(_ new: [OutlineHeading], current: Int?, emptyText: String) {
        loadViewIfNeeded()
        emptyLabel.stringValue = emptyText
        emptyLabel.isHidden = !new.isEmpty
        if new != headings {
            // A live reload keeps what the reader closed, as long as the
            // heading is still there.
            let closed = Set(items.filter { !$0.children.isEmpty && !outlineView.isItemExpanded($0) }.map(\.title))
            headings = new
            (items, roots) = OutlineItem.tree(new)
            outlineView.reloadData()
            // Parents come first, as an item can be expanded only if its parent is.
            for item in items where !item.children.isEmpty && !closed.contains(item.title) {
                outlineView.expandItem(item)
            }
        }
        select(current)
    }

    /// Selects a heading or, if it is inside a closed one, that.
    func select(_ index: Int?) {
        guard let index, items.indices.contains(index) else {
            outlineView.deselectAll(nil)
            return
        }
        var item: OutlineItem? = items[index]
        while let i = item, outlineView.row(forItem: i) < 0 { item = i.parent }
        let row = outlineView.row(forItem: item)
        guard row >= 0, row != outlineView.selectedRow else { return }
        outlineView.selectRowIndexes([row], byExtendingSelection: false)
        outlineView.scrollRowToVisible(row)
    }

    @objc private func rowClicked() {
        guard let item = outlineView.item(atRow: outlineView.clickedRow) as? OutlineItem else { return }
        onSelect?(item.index)
    }
}

extension OutlineSidebarController: NSOutlineViewDataSource, NSOutlineViewDelegate {

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        ((item as? OutlineItem)?.children ?? roots).count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        ((item as? OutlineItem)?.children ?? roots)[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? OutlineItem)?.children.isEmpty == false
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let item = item as? OutlineItem else { return nil }
        let id = NSUserInterfaceItemIdentifier("cell")
        let cell = outlineView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView ?? {
            let cell = NSTableCellView()
            let label = NSTextField(labelWithString: "")
            label.lineBreakMode = .byTruncatingTail
            label.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(label)
            cell.textField = label
            cell.identifier = id
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor),
                label.trailingAnchor.constraint(equalTo: cell.trailingAnchor),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }()
        cell.textField?.stringValue = item.title
        cell.toolTip = item.title
        return cell
    }
}

import AppKit

@MainActor
final class Sidebar: NSView, NSOutlineViewDataSource, NSOutlineViewDelegate, NSUserInterfaceValidations {
    var onOpen: ((URL) -> Void)?

    private struct Entry: Sendable {
        let url: URL
        let folder: Bool
    }

    private final class Node: NSObject {
        let entry: Entry?
        let title: String
        var children: [Node]?
        var pending: Task<Void, Never>?

        init(_ entry: Entry) {
            self.entry = entry
            title = entry.url.lastPathComponent
        }

        init(message: String) {
            entry = nil
            title = message
        }
    }

    private let tree = NSOutlineView()
    var edited=Set<URL>() {
        didSet {
            let changed=edited.symmetricDifference(oldValue)
            guard !changed.isEmpty else{return}
            let rows=tree.rows(in:tree.visibleRect)
            for row in rows.location..<rows.upperBound {
                guard let node=tree.item(atRow:row) as? Node,
                      let url=node.entry?.url.standardizedFileURL,changed.contains(url),
                      let cell=tree.view(atColumn:0,row:row,makeIfNecessary:false) as? NSTableCellView else{continue}
                style(cell,node)
            }
        }
    }
    private func style(_ cell:NSTableCellView,_ node:Node){
        let bold=node.entry.map{!$0.folder && edited.contains($0.url.standardizedFileURL)} ?? false
        cell.textField?.font = .systemFont(ofSize:NSFont.systemFontSize,weight:bold ? .bold:.regular)
    }
    func installMenu(_ file:NSMenu){
        guard let copy=file.copy() as? NSMenu else{return}
        for item in copy.items where ["Save","Save As…","Close Tab"].contains(item.title){
            item.representedObject=item.action.map(NSStringFromSelector)
            item.target=self
            item.action=#selector(fileAction(_:))
        }
        tree.menu=copy
    }
    @objc private func fileAction(_ item:NSMenuItem){
        guard let name=item.representedObject as? String else{return}
        if tree.clickedRow>=0,let node=tree.item(atRow:tree.clickedRow) as? Node,
           let entry=node.entry,!entry.folder {
            guard edited.contains(entry.url.standardizedFileURL) || entry.url==current || isOpen?(entry.url)==true else {return}
            onOpen?(entry.url)
        }
        NSApp.sendAction(NSSelectorFromString(name),to:NSApp.delegate,from:item)
    }
    var isOpen:((URL)->Bool)?
    @objc func validateUserInterfaceItem(_ item:NSValidatedUserInterfaceItem)->Bool{
        if item.action == #selector(fileAction(_:)),tree.clickedRow>=0,
           let entry=(tree.item(atRow:tree.clickedRow) as? Node)?.entry {
            return !entry.folder && isOpen?(entry.url)==true
        }
        return true
    }
    private var root: Node?
    private var current: URL?
    private var generation = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        let column = NSTableColumn(identifier: .init("Name"))
        column.minWidth = 60
        tree.addTableColumn(column)
        tree.outlineTableColumn = column
        tree.headerView = nil
        tree.style = .sourceList
        tree.rowHeight = 24
        tree.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        tree.dataSource = self
        tree.delegate = self
        tree.target = self
        tree.action = #selector(activateRow)
        tree.setAccessibilityLabel("Document folder")

        let scroll = NSScrollView(frame: bounds)
        scroll.autoresizingMask = [.width, .height]
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = tree
        addSubview(scroll)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var pinned:URL?
    func follow(_ file: URL?) {
        current = file
        let parent = pinned ?? file?.deletingLastPathComponent()
        if let root, root.entry?.url == parent {
            tree.expandItem(root)
            selectCurrent()
            return
        }
        generation &+= 1
        root?.pending?.cancel()
        root = parent.map { Node(Entry(url: $0, folder: true)) }
        tree.deselectAll(nil)
        tree.reloadData()
        if let root { tree.expandItem(root) }
    }

    private func selectCurrent() {
        guard let node = root?.children?.first(where: { $0.entry?.url == current }) else {
            tree.deselectAll(nil)
            return
        }
        let row = tree.row(forItem: node)
        guard row >= 0 else { return }
        tree.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        tree.scrollRowToVisible(row)
    }

    @objc private func activateRow() {
        let row = tree.clickedRow
        guard row >= 0, let node = tree.item(atRow: row) as? Node,
              let entry = node.entry else { return }
        if !entry.folder {
            onOpen?(entry.url)
        } else if tree.isItemExpanded(node) {
            tree.collapseItem(node)
        } else {
            tree.expandItem(node)
        }
    }

    // Only URL metadata crosses the actor boundary. Never enumerate on the UI thread.
    private nonisolated static func contents(of folder: URL) throws -> [Entry] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
        let urls = try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
        return try urls.compactMap { url -> Entry? in
            try Task.checkCancellation()
            let info = try? url.resourceValues(forKeys: keys)
            // Avoid directory cycles and treating application bundles as text.
            if info?.isPackage == true || info?.isSymbolicLink == true { return nil }
            return Entry(url: url, folder: info?.isDirectory == true)
        }.sorted {
            if $0.folder != $1.folder { return $0.folder }
            return $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending
        }
    }

    private func load(_ node: Node, folder: URL) {
        let version = generation
        node.children = [Node(message: "Loading…")]
        node.pending = Task { [weak self, weak node] in
            guard !Task.isCancelled else { return }
            let worker = Task.detached(priority: .userInitiated) { try Self.contents(of: folder) }
            let result = await withTaskCancellationHandler {
                await worker.result
            } onCancel: {
                worker.cancel()
            }
            guard let self, let node, generation == version, !Task.isCancelled else { return }
            node.pending = nil
            switch result {
            case .success(let entries):
                node.children = entries.isEmpty ? [Node(message: "Empty folder")] : entries.map(Node.init)
            case .failure(let error):
                node.children = [Node(message: error.localizedDescription)]
            }
            tree.reloadItem(node, reloadChildren: true)
            if node === root { selectCurrent() }
        }
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = item as? Node else { return root == nil ? 0 : 1 }
        guard let entry = node.entry, entry.folder else { return 0 }
        if node.children == nil { load(node, folder: entry.url) }
        return node.children?.count ?? 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if let node = item as? Node { return node.children![index] }
        return root!
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? Node)?.entry?.folder == true
    }

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        (item as? Node)?.entry != nil
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? Node else { return nil }
        let id = NSUserInterfaceItemIdentifier("SidebarRow")
        let cell: NSTableCellView
        if let reused = tree.makeView(withIdentifier: id, owner: self) as? NSTableCellView {
            cell = reused
        } else {
            cell = NSTableCellView(frame: NSRect(x: 0, y: 0, width: 160, height: 24))
            cell.identifier = id
            let icon = NSImageView(frame: NSRect(x: 0, y: 4, width: 16, height: 16))
            let label = NSTextField(labelWithString: "")
            label.frame = NSRect(x: 21, y: 3, width: 139, height: 18)
            label.autoresizingMask = [.width]
            label.lineBreakMode = .byTruncatingMiddle
            cell.addSubview(icon)
            cell.addSubview(label)
            cell.imageView = icon
            cell.textField = label
        }
        style(cell,node)
        cell.textField?.stringValue = node.title
        cell.textField?.textColor = node.entry == nil ? .secondaryLabelColor : .labelColor
        cell.imageView?.image = node.entry.flatMap {
            NSImage(systemSymbolName: $0.folder ? "folder" : "doc.text", accessibilityDescription: nil)
        }
        cell.toolTip = node.entry?.url.path ?? node.title
        return cell
    }
}

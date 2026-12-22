import AppKit

@MainActor
final class Sidebar: NSView, NSOutlineViewDataSource, NSOutlineViewDelegate, NSUserInterfaceValidations, NSMenuDelegate {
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
    var onMove: ((URL, URL?) -> Void)?
    var folderURL: URL? { root?.entry?.url }

    private var showHidden = false
    private var filter = ""
    private var contextEntry: Entry?
    private var canModifyEntry: Bool { !placeholder && contextEntry != nil && contextEntry?.url != folderURL }
    private var placeholder = false
    private var restoreExpansion = Set<URL>()

    private enum Command: String, CaseIterable {
        case newFile = "New File…", newFolder = "New Folder…"
        case rename = "Rename…", duplicate = "Duplicate", trash = "Move to Trash…"
        case refresh = "Refresh", collapse = "Collapse All"
        case hidden = "Show Hidden Files", filter = "Filter by Name…"
        case reveal = "Reveal in Finder", path = "Copy Full Path", name = "Copy Filename"
    }

    private func addFolderMenu(to menu: NSMenu) {
        menu.delegate = self
        var index = 0
        for command in Command.allCases {
            if [.rename, .refresh, .reveal].contains(command) {
                menu.insertItem(.separator(), at: index)
                index += 1
            }
            let item = NSMenuItem(title: command.rawValue, action: #selector(folderAction(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = command.rawValue
            menu.insertItem(item, at: index)
            index += 1
        }
        menu.insertItem(.separator(), at: index)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        // Keep the target stable if a directory finishes loading during menu tracking.
        let row = tree.clickedRow
        placeholder = false
        if row < 0 {
            contextEntry = root?.entry
        } else if let node = tree.item(atRow: row) as? Node {
            // Empty and loading rows belong to their containing folder.
            contextEntry = node.entry ?? (tree.parent(forItem: node) as? Node)?.entry
            placeholder = node.entry == nil
        } else {
            contextEntry = nil
        }
        for item in menu.items {
            switch command(for: item) {
            case .hidden: item.state = showHidden ? .on : .off
            case .filter: item.state = filter.isEmpty ? .off : .on
            default: break
            }
        }
    }

    private func command(for item: NSMenuItem) -> Command? {
        guard item.action == #selector(folderAction(_:)), let value = item.representedObject as? String else { return nil }
        return Command(rawValue: value)
    }

    private func prompt(_ title: String, initial: String, filtering: Bool = false) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = filtering ? "Match filenames in each folder. Leave blank to clear the filter." : "Enter a single name without a slash."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.stringValue = initial
        alert.accessoryView = field
        alert.addButton(withTitle: filtering ? "Apply" : "OK")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        field.selectText(nil)
        while alert.runModal() == .alertFirstButtonReturn {
            let value = field.stringValue
            if filtering || (!["", ".", ".."].contains(value) && !value.contains("/") && !value.utf8.contains(0)) {
                return value
            }
            alert.informativeText = "Choose a valid name other than . or .. without a slash."
            field.selectText(nil)
        }
        return nil
    }

    @objc private func folderAction(_ item: NSMenuItem) {
        guard let command = command(for: item) else { return }
        switch command {
        case .refresh: refresh()
        case .collapse:
            restoreExpansion.removeAll()
            tree.collapseItem(nil, collapseChildren: true)
        case .hidden:
            showHidden.toggle()
            refresh()
        case .filter:
            if let value = prompt("Filter by Name", initial: filter, filtering: true) {
                filter = value
                refresh()
            }
        default:
            guard let entry = contextEntry else { return }
            let url = entry.url
            let parent = url.deletingLastPathComponent()
            switch command {
            case .path, .name:
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command == .path ? url.path : url.lastPathComponent, forType: .string)
            case .reveal:
                Task.detached { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            case .newFile, .newFolder:
                let folder = entry.folder ? url : parent
                let directory = command == .newFolder
                guard let name = prompt(directory ? "New Folder" : "New File", initial: directory ? "Untitled Folder" : "Untitled.txt") else { return }
                let target = folder.appendingPathComponent(name, isDirectory: directory)
                performChange(expand: folder, open: directory ? nil : target) {
                    if directory {
                        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
                    } else {
                        try Data().write(to: target, options: .withoutOverwriting)
                    }
                }
            case .rename:
                guard canModifyEntry, let name = prompt("Rename", initial: url.lastPathComponent),
                      !name.utf8.elementsEqual(url.lastPathComponent.utf8) else { return }
                let target = parent.appendingPathComponent(name, isDirectory: entry.folder)
                performChange(move: (url, target)) { try FileManager.default.moveItem(at: url, to: target) }
            case .duplicate:
                guard canModifyEntry else { return }
                performChange {
                    let ext = entry.folder ? "" : url.pathExtension
                    let stem = ext.isEmpty ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
                    for number in 1...Int.max {
                        let suffix = number == 1 ? " copy" : " copy \(number)"
                        let name = stem + suffix + (ext.isEmpty ? "" : "." + ext)
                        let target = parent.appendingPathComponent(name, isDirectory: entry.folder)
                        if FileManager.default.fileExists(atPath: target.path) { continue }
                        try FileManager.default.copyItem(at: url, to: target)
                        return
                    }
                }
            case .trash:
                guard canModifyEntry else { return }
                let alert = NSAlert()
                alert.messageText = "Move “\(url.lastPathComponent)” to the Trash?"
                alert.informativeText = url.path
                let trash = alert.addButton(withTitle: "Move to Trash")
                trash.hasDestructiveAction = true
                trash.keyEquivalent = ""
                alert.addButton(withTitle: "Cancel")
                guard alert.runModal() == .alertFirstButtonReturn else { return }
                performChange(move: (url, nil)) { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }
            default: break
            }
        }
    }

    private func performChange(expand: URL? = nil, open: URL? = nil, move: (URL, URL?)? = nil,
                               operation: @escaping @Sendable () throws -> Void) {
        let originalRoot = folderURL
        Task {
            do {
                try await Task.detached(priority: .userInitiated, operation: operation).value
                if let move { onMove?(move.0, move.1) }
                if folderURL == originalRoot {
                    refresh(expand: expand)
                    if let open { onOpen?(open) }
                }
            } catch {
                NSAlert(error: error).runModal()
            }
        }
    }

    private func refresh(expand: URL? = nil) {
        guard let root, let entry = root.entry else { return }
        for row in 0..<tree.numberOfRows {
            if let node = tree.item(atRow: row) as? Node, tree.isItemExpanded(node), let url = node.entry?.url {
                restoreExpansion.insert(url)
            }
        }
        if let expand { restoreExpansion.insert(expand) }
        generation &+= 1
        root.pending?.cancel()
        let replacement = Node(entry)
        self.root = replacement
        tree.reloadData()
        restoreExpansion.remove(entry.url)
        tree.expandItem(replacement)
    }

    func installMenu(_ file:NSMenu){
        guard let copy=file.copy() as? NSMenu else{return}
        for item in copy.items where ["Save","Save As…","Close Tab"].contains(item.title){
            item.representedObject=item.action.map(NSStringFromSelector)
            item.target=self
            item.action=#selector(fileAction(_:))
        }
        addFolderMenu(to: copy)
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
        if let menuItem = item as? NSMenuItem, let command = command(for: menuItem) {
            switch command {
            case .rename, .duplicate, .trash: return canModifyEntry
            case .refresh, .collapse, .hidden, .filter: return root != nil
            default: return contextEntry != nil
            }
        }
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
        restoreExpansion.removeAll()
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
    private nonisolated static func contents(of folder: URL, hidden: Bool, filter: String) throws -> [Entry] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
        let urls = try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: Array(keys), options: hidden ? [] : [.skipsHiddenFiles])
        return try urls.compactMap { url -> Entry? in
            try Task.checkCancellation()
            let info = try? url.resourceValues(forKeys: keys)
            // Avoid directory cycles and treating application bundles as text.
            if info?.isPackage == true || info?.isSymbolicLink == true { return nil }
            let directory = info?.isDirectory == true
            if !directory && !filter.isEmpty && !url.lastPathComponent.localizedStandardContains(filter) { return nil }
            return Entry(url: url, folder: directory)
        }.sorted {
            if $0.folder != $1.folder { return $0.folder }
            return $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending
        }
    }

    private func load(_ node: Node, folder: URL) {
        let version = generation, hidden = showHidden, filter = self.filter
        node.children = [Node(message: "Loading…")]
        node.pending = Task { [weak self, weak node] in
            guard !Task.isCancelled else { return }
            let worker = Task.detached(priority: .userInitiated) { try Self.contents(of: folder, hidden: hidden, filter: filter) }
            let result = await withTaskCancellationHandler {
                await worker.result
            } onCancel: {
                worker.cancel()
            }
            guard let self, let node, generation == version, !Task.isCancelled else { return }
            node.pending = nil
            switch result {
            case .success(let entries):
                node.children = entries.isEmpty ? [Node(message: filter.isEmpty ? "Empty folder" : "No matches")] : entries.map(Node.init)
            case .failure(let error):
                node.children = [Node(message: error.localizedDescription)]
            }
            tree.reloadItem(node, reloadChildren: true)
            if tree.isItemExpanded(node) {
                for child in node.children ?? [] {
                    if let entry = child.entry, entry.folder, restoreExpansion.remove(entry.url) != nil {
                        tree.expandItem(child)
                    }
                }
            }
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

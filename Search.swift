import AppKit

@MainActor final class SearchWindows {
    private var finder: FolderFinder?
    private var comparison: FileComparison?

    init() {}

    func find(in folder: URL?, open: @escaping (URL, Int) -> Void) {
        guard let root = folder ?? choose("Choose Search Folder", directory: true) else { return }
        finder?.window.close()
        finder = FolderFinder(root, open: open)
    }

    func compare() {
        guard let left = choose("Choose Left File"),
              let right = choose("Choose Right File") else { return }
        comparison?.window.close()
        comparison = FileComparison(left, right)
    }

    private func choose(_ title: String, directory: Bool = false) -> URL? {
        let panel = NSOpenPanel()
        panel.message = title
        panel.canChooseDirectories = directory
        panel.canChooseFiles = !directory
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }
}

private func readSearchText(_ url: URL) throws -> String {
    let data = try Data(contentsOf: url)
    let utf16 = data.starts(with: [255, 254]) || data.starts(with: [254, 255])
    guard utf16 || !data.contains(0),
          let text = String(data: data, encoding: utf16 ? .utf16 : .utf8)
            ?? String(data: data, encoding: .windowsCP1252) else {
        throw CocoaError(.fileReadInapplicableStringEncoding, userInfo: [NSURLErrorKey: url])
    }
    return text.replacingOccurrences(of: "\r\n", with: "\n")
        .replacingOccurrences(of: "\r", with: "\n")
}

@MainActor private class ResultsWindow: NSObject, NSWindowDelegate {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 600),
                          styleMask: [.titled, .closable, .resizable, .miniaturizable],
                          backing: .buffered, defer: false)
    let status = NSTextField(labelWithString: "")
    var job: Task<Void, Never>?

    func show(_ title: String, header: NSView, body: NSView) {
        window.title = title
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentMinSize = NSSize(width: 520, height: 300)
        status.textColor = .secondaryLabelColor
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        status.lineBreakMode = .byTruncatingMiddle
        let content = NSView(frame: window.contentLayoutRect)
        window.contentView = content
        for view in [header, body, status] {
            content.addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
            view.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12).isActive = true
            view.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12).isActive = true
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            body.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 10),
            status.topAnchor.constraint(equalTo: body.bottomAnchor, constant: 8),
            status.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -10)
        ])
        window.setContentSize(NSSize(width: 960, height: 600))
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { job?.cancel() }
}

private struct Matches: Sendable {
    struct Hit: Sendable {
        let url: URL
        let line: Int
        let label: String
    }
    var hits = [Hit]()
    var skipped = 0
    var limited = false

    static func scan(_ root: URL, query: String) throws -> Matches {
        var result = Matches()
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { _, _ in result.skipped += 1; return true }) else {
            throw CocoaError(.fileReadUnknown)
        }
        for case let url as URL in files {
            try Task.checkCancellation()
            autoreleasepool {
                guard let info = try? url.resourceValues(forKeys: keys),
                      info.isRegularFile == true, info.isSymbolicLink != true else { return }
                guard (info.fileSize ?? 0) <= 16 * 1024 * 1024,
                      let text = try? readSearchText(url) else { result.skipped += 1; return }
                let relative = url.pathComponents.dropFirst(root.pathComponents.count).joined(separator: "/")
                var line = 0
                text.enumerateLines { value, stop in
                    line += 1
                    if Task.isCancelled { stop = true; return }
                    guard let match = value.range(of: query, options: .caseInsensitive) else { return }
                    let start = value.index(match.lowerBound, offsetBy: -60, limitedBy: value.startIndex)
                        ?? value.startIndex
                    let snippet = value[start...].prefix(240)
                    result.hits.append(Hit(url: url, line: line, label: "\(relative):\(line)    \(snippet)"))
                    if result.hits.count == 5000 { result.limited = true; stop = true }
                }
            }
            if result.limited { break }
        }
        return result
    }
}

@MainActor private final class FolderFinder: ResultsWindow, NSTableViewDataSource, NSTableViewDelegate {
    let root: URL
    let open: (URL, Int) -> Void
    let field = NSSearchField()
    let table = NSTableView()
    var hits = [Matches.Hit]()

    init(_ root: URL, open: @escaping (URL, Int) -> Void) {
        self.root = root
        self.open = open
        super.init()
        field.placeholderString = "Find in \(root.path) — press Return"
        field.sendsWholeSearchString = true
        field.target = self
        field.action = #selector(search)
        let button = NSButton(title: "Find", target: self, action: #selector(search))
        let header = NSStackView(views: [field, button])
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        table.headerView = nil
        table.rowHeight = 24
        table.usesAlternatingRowBackgroundColors = true
        let column = NSTableColumn(identifier: .init("match"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(activate)
        scroll.documentView = table
        status.stringValue = "Case-insensitive search • Click a matching line to open it"
        show("Find in Folder — \(root.lastPathComponent)", header: header, body: scroll)
        window.makeFirstResponder(field)
    }

    @objc func search() {
        job?.cancel()
        hits.removeAll()
        table.reloadData()
        let query = field.stringValue
        guard !query.isEmpty else { status.stringValue = root.path; return }
        status.stringValue = "Searching \(root.path)…"
        let worker = Task.detached(priority: .userInitiated) { [root] in
            try Matches.scan(root, query: query)
        }
        job = Task { [weak self] in
            let result = await withTaskCancellationHandler {
                await worker.result
            } onCancel: { worker.cancel() }
            guard let self, !Task.isCancelled else { return }
            switch result {
            case .success(let matches):
                hits = matches.hits
                table.reloadData()
                status.stringValue = "\(matches.limited ? "First " : "")\(hits.count) matching lines • \(matches.skipped) skipped • \(root.path)"
            case .failure(let error): status.stringValue = error.localizedDescription
            }
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { hits.count }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("hit")
        let label = tableView.makeView(withIdentifier: id, owner: nil) as? NSTextField
            ?? NSTextField(labelWithString: "")
        label.identifier = id
        label.lineBreakMode = .byTruncatingTail
        label.stringValue = hits[row].label
        label.toolTip = label.stringValue
        return label
    }

    @objc func activate() {
        let row = table.clickedRow
        guard hits.indices.contains(row) else { return }
        open(hits[row].url, hits[row].line)
    }
}

private struct LineComparison: Sendable {
    var left = ""
    var right = ""
    var removed = [NSRange]()
    var added = [NSRange]()
    var positional = false

    init(_ first: URL, _ second: URL) throws {
        let a = try readSearchText(first).components(separatedBy: "\n")
        let b = try readSearchText(second).components(separatedBy: "\n")
        var i = 0, j = 0
        var endA = a.count, endB = b.count
        while i < endA && i < endB && a[i] == b[i] {
            left += a[i] + "\n"
            i += 1
        }
        right = left
        j = i
        while endA > i && endB > j && a[endA - 1] == b[endB - 1] {
            endA -= 1
            endB -= 1
        }
        // Bound the worst-case cost of Myers diff on unrelated large files.
        positional = max(endA - i, endB - j) > 5000 && endA > i && endB > j
        var deletes = Set<Int>(), inserts = Set<Int>()
        if !positional && endA > i && endB > j {
            for change in b[j..<endB].difference(from: a[i..<endA]) {
                switch change {
                case .remove(let offset, _, _): deletes.insert(i + offset)
                case .insert(let offset, _, _): inserts.insert(j + offset)
                }
            }
        }
        var x = left.utf16.count, y = x
        while i < endA || j < endB {
            try Task.checkCancellation()
            let deletion = i < endA && (j == endB || deletes.contains(i))
            let insertion = j < endB && (i == endA || inserts.contains(j))
            let takeA = deletion || !insertion
            let takeB = insertion || !deletion
            let l = (takeA ? a[i] : "") + "\n"
            let r = (takeB ? b[j] : "") + "\n"
            let m = l.utf16.count, n = r.utf16.count
            if deletion || insertion || l != r {
                if takeA { removed.append(NSRange(location: x, length: m)) }
                if takeB { added.append(NSRange(location: y, length: n)) }
            }
            left += l
            right += r
            x += m
            y += n
            if takeA { i += 1 }
            if takeB { j += 1 }
        }
        for line in a[endA...] {
            left += line + "\n"
            right += line + "\n"
        }
    }
}

@MainActor private final class FileComparison: ResultsWindow {
    let left = NSTextView.scrollableTextView()
    let right = NSTextView.scrollableTextView()
    var syncing = false

    init(_ first: URL, _ second: URL) {
        super.init()
        let names = NSStackView(views: [first, second].map { url in
            let label = NSTextField(labelWithString: url.path)
            label.lineBreakMode = .byTruncatingMiddle
            label.toolTip = url.path
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            return label
        })
        names.distribution = .fillEqually
        let panes = NSStackView(views: [left, right])
        panes.distribution = .fillEqually
        panes.alignment = .height
        for pane in [left, right] {
            pane.hasHorizontalScroller = true
            pane.hasVerticalScroller = true
            pane.borderType = .bezelBorder
            let text = pane.documentView as! NSTextView
            text.isEditable = false
            text.isHorizontallyResizable = true
            text.autoresizingMask = [.width]
            let size = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            text.maxSize = size
            text.textContainer?.widthTracksTextView = false
            text.textContainer?.containerSize = size
            pane.contentView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(scrolled(_:)),
                name: NSView.boundsDidChangeNotification, object: pane.contentView)
        }
        status.stringValue = "Comparing…"
        show("Compare Files", header: names, body: panes)
        let worker = Task.detached(priority: .userInitiated) { try LineComparison(first, second) }
        job = Task { [weak self] in
            let result = await withTaskCancellationHandler {
                await worker.result
            } onCancel: { worker.cancel() }
            guard let self, !Task.isCancelled else { return }
            switch result {
            case .success(let diff):
                display(diff.left, in: left, ranges: diff.removed, color: .systemRed)
                display(diff.right, in: right, ranges: diff.added, color: .systemGreen)
                status.stringValue = diff.removed.isEmpty && diff.added.isEmpty
                    ? "Identical text (ignoring line ending style)"
                    : "\(diff.removed.count) removed (red) • \(diff.added.count) added (green)" +
                      (diff.positional ? " • Large change compared by position" : "")
            case .failure(let error): status.stringValue = error.localizedDescription
            }
        }
    }

    private func display(_ string: String, in pane: NSScrollView, ranges: [NSRange], color: NSColor) {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = 19
        style.maximumLineHeight = 19
        let value = NSMutableAttributedString(string: string, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular),
            .foregroundColor: NSColor.textColor, .paragraphStyle: style
        ])
        for range in ranges {
            value.addAttribute(.backgroundColor, value: color.withAlphaComponent(0.25), range: range)
        }
        (pane.documentView as? NSTextView)?.textStorage?.setAttributedString(value)
    }

    @objc func scrolled(_ note: Notification) {
        guard !syncing, let source = note.object as? NSClipView else { return }
        let target = source === left.contentView ? right : left
        syncing = true
        defer { syncing = false }
        var bounds = target.contentView.bounds
        bounds.origin.y = source.bounds.origin.y
        target.contentView.scroll(to: target.contentView.constrainBoundsRect(bounds).origin)
        target.reflectScrolledClipView(target.contentView)
    }
}

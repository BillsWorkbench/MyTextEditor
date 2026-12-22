import AppKit

@MainActor final class TextTools: NSObject {
    private unowned let editor: NSTextView
    var encoding: String.Encoding = .utf8
    var newline = "\n"
    var indent = "    "
    var onChange: (() -> Void)?
    private let formats: [(String, String.Encoding)] = [
        ("UTF-8", .utf8), ("ASCII", .ascii), ("Windows-1252", .windowsCP1252),
        ("ISO-8859-1", .isoLatin1)
    ]
    var encodingLabel: String {
        formats.first { $0.1 == encoding }?.0 ?? String.localizedName(of: encoding)
    }
    private let endings = [("LF", "\n"), ("CRLF", "\r\n"), ("CR", "\r")]
    init(_ e: NSTextView) { editor = e; super.init() }

    private enum Transform: String, CaseIterable {
        case upper = "Uppercase", lower = "Lowercase", title = "Title Case"
        case ascending = "Sort Lines Ascending", descending = "Sort Lines Descending"
        case unique = "Remove Duplicate Lines", empty = "Remove Empty Lines"
        case trim = "Trim Trailing Whitespace", spaces = "Tabs to Spaces", tabs = "Spaces to Tabs"
    }

    func addMenu(_ menu: NSMenu) {
        func group(_ title: String) -> NSMenu {
            let child = NSMenu(title: title)
            menu.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = child
            return child
        }
        func add(_ parent: NSMenu, _ title: String, _ action: Selector,
                 _ key: String = "", _ flags: NSEvent.ModifierFlags = .command, tag: Int = 0) {
            let item = parent.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.target = self
            item.keyEquivalentModifierMask = flags
            item.tag = tag
        }
        add(menu, "Find…", #selector(showFind), "f")
        add(menu, "Find and Replace…", #selector(showFind), "f", [.command,.option], tag: 1)
        add(menu, "Find Next", #selector(nextMatch), "g")
        add(menu, "Find Previous", #selector(previousMatch), "g", [.command,.shift])
        add(menu, "Go to Line…", #selector(goToLine), "g", .control)
        menu.addItem(.separator())
        let transforms = group("Transform")
        for op in Transform.allCases { add(transforms, op.rawValue, #selector(transform)) }
        let enc = group("Convert Encoding")
        for (i, format) in formats.enumerated() {
            add(enc, format.0, #selector(convert), tag: i)
        }
        let lines = group("Line Endings")
        for (i, ending) in endings.enumerated() {
            add(lines, ending.0, #selector(changeEnding), tag: i)
        }
    }

    @discardableResult private func apply(_ value: String, to range: NSRange) -> Bool {
        let text = value.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let original = editor.selectedRange()
        let whole = range.location == 0 && range.length == editor.string.utf16.count
        guard editor.shouldChangeText(in: range, replacementString: text),
              let storage = editor.textStorage else { return false }
        storage.replaceCharacters(in: range, with: text)
        editor.didChangeText()
        if whole && original != range {
            let string = storage.string as NSString
            var position = min(original.location, string.length)
            if position < string.length { position = string.rangeOfComposedCharacterSequence(at: position).location }
            select(NSRange(location: position, length: 0))
        } else {
            select(NSRange(location: range.location, length: text.utf16.count))
        }
        return true
    }

    private func select(_ range: NSRange) {
        editor.setSelectedRange(range)
        editor.scrollRangeToVisible(range)
    }

    @objc private func changeEnding(_ item: NSMenuItem) {
        let value = endings[item.tag].1
        if newline != value { newline = value; onChange?() }
    }

    @objc private func convert(_ item: NSMenuItem) {
        let (name, target) = formats[item.tag]
        let source = editor.string
        if !source.canBeConverted(to: target) {
            var result = "", examples = [String]()
            var count = 0, line = 1
            for scalar in source.unicodeScalars {
                if scalar.isASCII || String(scalar).canBeConverted(to: target) {
                    result.unicodeScalars.append(scalar)
                } else {
                    count += 1
                    if examples.count < 10 {
                        let code = String(format: "U+%04X", scalar.value)
                        examples.append("Line \(line)   \(code)   “\(scalar)” → ?")
                    }
                    result += "?"
                }
                if scalar == "\n" { line += 1 }
            }
            let alert = NSAlert()
            alert.messageText = "\(count) characters cannot be stored in \(name)"
            alert.informativeText = examples.joined(separator: "\n") +
                (count > examples.count ? "\n… and \(count - examples.count) more" : "")
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Replace All with ? and Convert")
            guard count > 0, alert.runModal() == .alertSecondButtonReturn,
                  editor.string == source,
                  apply(result, to: NSRange(location: 0, length: source.utf16.count)) else { return }
        }
        encoding = target
        onChange?()
    }

    @objc private func transform(_ item: NSMenuItem) {
        guard let op = Transform(rawValue: item.title) else { return }
        let source = editor.string as NSString
        var range = editor.selectedRange()
        if range.length == 0 { range = NSRange(location: 0, length: source.length) }
        let input = source.substring(with: range)
        guard !input.isEmpty else { return }
        let output: String
        switch op {
        case .upper: output = input.uppercased()
        case .lower: output = input.lowercased()
        case .title: output = input.capitalized
        case .trim:
            output = input.replacingOccurrences(of: "(?m)[ \\t]+$", with: "", options: .regularExpression)
        case .spaces, .tabs:
            let unit = String(repeating: " ", count: indent.isEmpty || indent.contains("\t") ? 4 : indent.count)
            output = op == .spaces ? input.replacingOccurrences(of: "\t", with: unit)
                : input.replacingOccurrences(of: unit, with: "\t")
        default:
            var lines = input.components(separatedBy: "\n")
            let trailing = input.hasSuffix("\n")
            if trailing { lines.removeLast() }
            switch op {
            case .ascending: lines.sort { $0.localizedStandardCompare($1) == .orderedAscending }
            case .descending: lines.sort { $0.localizedStandardCompare($1) == .orderedDescending }
            case .unique:
                var seen = Set<String>()
                lines = lines.filter { seen.insert($0).inserted }
            case .empty: lines.removeAll { $0.allSatisfy { $0.isWhitespace } }
            default: break
            }
            output = lines.joined(separator: "\n") + (trailing && !lines.isEmpty ? "\n" : "")
        }
        if output != input { apply(output, to: range) }
    }

    @objc private func goToLine() {
        let alert = NSAlert()
        alert.messageText = "Go to Line"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Go")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let text = editor.string as NSString
        guard let number = Int(field.stringValue), number > 0 else { NSSound.beep(); return }
        var offset = 0
        for _ in 1..<number {
            let hit = text.range(of: "\n", range: NSRange(location: offset, length: text.length - offset))
            guard hit.location != NSNotFound else { NSSound.beep(); return }
            offset = NSMaxRange(hit)
        }
        select(NSRange(location: offset, length: 0))
    }

    private lazy var query = NSTextField(string: "")
    private lazy var replacement = NSTextField(string: "")
    private lazy var regex = NSButton(checkboxWithTitle: "Regular expression", target: nil, action: nil)
    private lazy var matchCase = NSButton(checkboxWithTitle: "Match case", target: nil, action: nil)
    private lazy var status = NSTextField(labelWithString: "")
    private lazy var panel: NSPanel = {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 192),
                        styleMask: [.titled,.closable,.utilityWindow], backing: .buffered, defer: false)
        p.title = "Find and Replace"
        p.isFloatingPanel = true
        p.isReleasedWhenClosed = false
        query.placeholderString = "Find"
        query.target = self
        query.action = #selector(nextMatch)
        replacement.placeholderString = "Replace with  ($1 for a regex capture)"
        let buttons = NSStackView()
        for (title, action) in [("Previous", #selector(previousMatch)), ("Next", #selector(nextMatch)),
                                ("Replace", #selector(replaceOne)), ("Replace All", #selector(replaceAll))] {
            buttons.addArrangedSubview(NSButton(title: title, target: self, action: action))
        }
        status.lineBreakMode = .byTruncatingTail
        let options = NSStackView(views: [regex, matchCase])
        for (i, view) in [query, replacement, options, buttons, status].enumerated() {
            view.frame = NSRect(x: 15, y: 151 - 34*i, width: 410, height: 26)
            p.contentView?.addSubview(view)
        }
        p.center()
        return p
    }()

    @objc private func showFind(_ sender: NSMenuItem) {
        let range = editor.selectedRange()
        if range.length > 0 && range.length < 1024 {
            let value = (editor.string as NSString).substring(with: range)
            if !value.contains("\n") { query.stringValue = value }
        }
        panel.makeKeyAndOrderFront(nil)
        let field = sender.tag == 1 && !query.stringValue.isEmpty ? replacement : query
        field.selectText(nil)
    }

    @objc private func nextMatch() { search() }
    @objc private func previousMatch() { search(backwards: true) }
    @objc private func replaceOne() { search(replace: true) }
    @objc private func replaceAll() { search(replace: true, all: true) }

    private func search(backwards: Bool = false, replace: Bool = false, all: Bool = false) {
        let pattern = query.stringValue
        guard !pattern.isEmpty else {
            panel.makeKeyAndOrderFront(nil)
            query.selectText(nil)
            return
        }
        let literal = regex.state != .on
        var options: NSRegularExpression.Options = [.anchorsMatchLines]
        if matchCase.state != .on { options.insert(.caseInsensitive) }
        if literal { options.insert(.ignoreMetacharacters) }
        do {
            let expression = try NSRegularExpression(pattern: pattern, options: options)
            let source = editor.string
            let full = NSRange(location: 0, length: source.utf16.count)
            let selected = editor.selectedRange()
            let template = literal ? NSRegularExpression.escapedTemplate(for: replacement.stringValue)
                                   : replacement.stringValue
            if all {
                let buffer = NSMutableString(string: source)
                let count = expression.replaceMatches(in: buffer, range: full, withTemplate: template)
                if count > 0 { guard apply(buffer as String, to: full) else { return } }
                status.stringValue = "Replaced \(count) matches"
                return
            }
            var first, last, previous, following, current: NSTextCheckingResult?
            expression.enumerateMatches(in: source, range: full) { hit, _, stop in
                guard let hit else { return }
                if first == nil { first = hit }
                last = hit
                if hit.range == selected { current = hit; if replace { stop.pointee = true }; return }
                if NSMaxRange(hit.range) <= selected.location { previous = hit }
                if hit.range.location >= NSMaxRange(selected) {
                    if following == nil { following = hit }
                    if !backwards || previous != nil { stop.pointee = true }
                }
            }
            if replace, let current {
                let value = expression.replacementString(for: current, in: source, offset: 0, template: template)
                if apply(value, to: current.range) { status.stringValue = "Replaced 1 match" }
                return
            }
            guard let hit = backwards ? previous ?? last : following ?? first else {
                status.stringValue = "No matches"
                NSSound.beep()
                return
            }
            select(hit.range)
            status.stringValue = replace ? "Match selected. Press Replace to change it." : ""
        } catch { status.stringValue = error.localizedDescription }
    }
}

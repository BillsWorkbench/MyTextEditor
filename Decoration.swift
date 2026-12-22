import AppKit

@MainActor private final class DecorationOverlay: NSView {
    var symbols: [(NSPoint, String)] = []
    var ticks: [Int] = []
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.systemOrange.setFill()
        for y in ticks { NSRect(x: 0, y: CGFloat(y), width: bounds.width, height: 2).fill() }
        let style: [NSAttributedString.Key: Any] = [
            .foregroundColor: NSColor.secondaryLabelColor,
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        ]
        for (p, label) in symbols { (label as NSString).draw(at: p, withAttributes: style) }
    }
}

@MainActor final class Decoration {
    private weak var editor: NSTextView?
    private let symbols = DecorationOverlay()
    private let rail = DecorationOverlay()
    private var previous = NSRange()
    private var language = ""
    private var matches: [NSRange] = []
    private var options = [true, true, false, false, true, true, true, false]
    private var rendering = false
    var togglePreview:(()->Void)?

    init(_ e: NSTextView) { editor = e }

    func addMenu(_ menu: NSMenu) {
        for (i, title) in ["Syntax Highlighting", "Matching Brackets", "Show Invisible Characters",
                           "Highlight Non-ASCII", "Highlight Occurrences", "Show Scrollbar Matches",
                           "Highlight Current Line", "Highlight Trailing Whitespace", "Markdown Preview"].enumerated() {
            let item = menu.addItem(withTitle: title, action: #selector(choose(_:)),
                                    keyEquivalent: i == 8 ? "v" : i == 2 ? "i" : "")
            item.target = self
            item.tag = i
            item.keyEquivalentModifierMask = [.command, .shift]
            if i < options.count { item.state = options[i] ? .on : .off }
        }
    }

    @objc private func choose(_ sender: NSMenuItem) {
        if sender.tag == options.count { togglePreview?(); return }
        options[sender.tag].toggle()
        sender.state = options[sender.tag] ? .on : .off
        refresh(language: language, matches: matches)
    }

    // Match ranges are in document order, as returned by NSRegularExpression.
    private func lowerBound(_ offset: Int) -> Int {
        var a = 0, b = matches.count
        while a < b {
            let mid = (a + b) / 2
            if matches[mid].location < offset { a = mid + 1 } else { b = mid }
        }
        return a
    }

    private func indicators(_ e: NSTextView, _ count: Int) {
        guard options[5], count > 0, !matches.isEmpty, let scroll = e.enclosingScrollView else {
            rail.removeFromSuperview()
            return
        }
        let clip = scroll.contentView.frame
        let bar = scroll.verticalScroller?.frame ?? .zero
        let x = bar.width > 0 && scroll.hasVerticalScroller ? bar.midX - 3 : clip.maxX - 6
        rail.frame = NSRect(x: x, y: clip.minY, width: 6, height: clip.height)
        if rail.superview !== scroll { scroll.addSubview(rail, positioned: .above, relativeTo: nil) }
        let h = max(1, Int(clip.height) - 2)
        rail.ticks.removeAll(keepingCapacity: true)
        var i = 0
        while i < matches.count {
            let p = matches[i].location
            if p >= count { break }
            let y = p * h / count
            rail.ticks.append(y)
            // Skip dense clusters in one lookup per occupied pixel.
            let next = ((y + 1) * count + h - 1) / h
            i += 1
            if i < matches.count && matches[i].location < next { i = lowerBound(next) }
        }
        rail.needsDisplay = true
    }

    func refresh(language: String, matches: [NSRange]) {
        guard !rendering, let e = editor, let lm = e.layoutManager,
              let tc = e.textContainer, let storage = e.textStorage else { return }
        rendering = true
        defer { rendering = false }
        self.language = language.lowercased()
        self.matches = matches
        let n = storage.length
        indicators(e, n)
        symbols.removeFromSuperview()
        let old = NSIntersectionRange(previous, NSRange(location: 0, length: n))
        if old.length > 0 {
            for key in [NSAttributedString.Key.foregroundColor, .backgroundColor] {
                lm.removeTemporaryAttribute(key, forCharacterRange: old)
            }
        }
        let origin = e.textContainerOrigin
        let rect = e.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
        let glyphs = lm.glyphRange(forBoundingRect: rect, in: tc)
        var visible = lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        guard visible.location < n, visible.length > 0 else { return }
        visible.length = min(visible.length, n - visible.location, 65536)
        previous = visible
        let source = storage.mutableString
        let slice = source.substring(with: visible)
        let text = slice as NSString
        func mark(_ r: NSRange, _ color: NSColor, foreground: Bool = false) {
            let clipped = NSIntersectionRange(visible, r)
            if clipped.length > 0 {
                lm.addTemporaryAttribute(foreground ? .foregroundColor : .backgroundColor,
                                         value: color, forCharacterRange: clipped)
            }
        }
        let base = visible.location
        if options[6],e.selectedRange().length==0,e.selectedRange().location<n {
            mark(source.lineRange(for:e.selectedRange()),NSColor.systemBlue.withAlphaComponent(0.055))
        }
        if options[7] {
            var end=visible.location
            while end<visible.upperBound {
                let c=source.character(at:end)
                if c==32 || c==9 {
                    let start=end
                    repeat {end+=1} while end<visible.upperBound && [32,9].contains(source.character(at:end))
                    if end==n || [10,13].contains(source.character(at:end)) {
                        mark(NSRange(location:start,length:end-start),NSColor.systemOrange.withAlphaComponent(0.27))
                    }
                } else {end+=1}
            }
        }
        if options[0], let regex = grammar() {
            let colors: [NSColor] = [.systemGreen, .systemRed, .systemPurple, .systemBlue, .systemOrange]
            for token in regex.matches(in: slice, range: NSRange(location: 0, length: text.length)) {
                for group in 1...token.numberOfRanges where token.range(at: group).location != NSNotFound {
                    mark(NSRange(location: base + token.range.location, length: token.range.length),
                         colors[group - 1], foreground: true)
                    break
                }
            }
        }
        if options[2] || options[3] {
            symbols.symbols.removeAll(keepingCapacity: true)
            let labels: [unichar: String] = [32:"·", 9:"→", 10:"¶", 13:"↵", 160:"⍽", 8203:"⁝", 65279:"⁝"]
            for i in 0..<text.length {
                let c = text.character(at: i)
                let p = i + base
                let hidden = c == 160 || (8203...8207).contains(c) || c == 65279 ||
                    (8234...8238).contains(c) || (8288...8297).contains(c) || c < 9 || (14...31).contains(c)
                if (options[3] && c > 127) || (options[2] && hidden) {
                    mark(source.rangeOfComposedCharacterSequence(at: p), NSColor.systemPink.withAlphaComponent(0.26))
                }
                guard options[2], let label = labels[c] ?? (hidden ? "⁝" : nil) else { continue }
                let g = lm.glyphIndexForCharacter(at: p)
                let line = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
                let point = NSPoint(x: origin.x + line.minX + lm.location(forGlyphAt: g).x - e.visibleRect.minX,
                                    y: origin.y + line.minY - e.visibleRect.minY)
                symbols.symbols.append((point, label))
            }
            if !symbols.symbols.isEmpty {
                symbols.frame = e.visibleRect
                e.addSubview(symbols)
                symbols.needsDisplay = true
            }
        }
        if options[4] {
            var i = max(0, lowerBound(base) - 1)
            while i < matches.count && matches[i].location < visible.upperBound {
                mark(matches[i], NSColor.systemYellow.withAlphaComponent(0.48))
                i += 1
            }
        }
        if options[1], e.selectedRange().length == 0 {
            let caret = e.selectedRange().location - base
            let pairs: [unichar: unichar] = [40:41, 91:93, 123:125, 41:40, 93:91, 125:123]
            for i in [caret, caret - 1] where i >= 0 && i < text.length {
                let c = text.character(at: i)
                guard let mate = pairs[c] else { continue }
                let step = c < mate ? 1 : -1
                var j = i + step, depth = 1
                while j >= 0 && j < text.length {
                    let t = text.character(at: j)
                    if t == c { depth += 1 }
                    if t == mate { depth -= 1 }
                    if depth == 0 {
                        for k in [i,j] {
                            mark(NSRange(location: base + k, length: 1), NSColor.systemTeal.withAlphaComponent(0.45))
                        }
                        return
                    }
                    j += step
                }
            }
        }
    }

    private var grammars: [String: NSRegularExpression] = [:]
    private func grammar() -> NSRegularExpression? {
        if let regex = grammars[language] { return regex }
        var comment = #"//[^\r\n]*|/\*[\s\S]*?(?:\*/|\z)"#
        var special = #"\b[A-Z][a-zA-Z0-9_]*\b|\$[\w]+"#
        switch language {
        case "md", "markdown":
            let r = try? NSRegularExpression(pattern: ##"(?m)(^#{1,6}[ \t].*$)|(`[^`\n]+`)|(\*\*[^*\n]+\*\*)|(\[[^\]\n]+\]\([^)\n]+\))|(^[ \t]*[-*>+])"##)
            grammars[language] = r
            return r
        case "php", "phtml":
            comment += #"|#[^\r\n]*|<!--[\s\S]*?(?:-->|\z)"#
            special += #"|</?[\w:-]+|<\?php|\?>"#
        case "ps1", "psm1", "psd1", "powershell":
            comment = #"<#[\s\S]*?(?:#>|\z)|#[^\r\n]*"#
            special += #"|\b\w+-\w+"#
        case "py","rb","sh","bash","zsh","yaml","yml","toml": comment = #"#[^\r\n]*"#
        case "html","htm","xml","svg":
            comment = #"<!--[\s\S]*?(?:-->|\z)"#
            special = #"</?[\w:-]+"#
        case "sql","lua": comment = #"--[^\r\n]*|/\*[\s\S]*?(?:\*/|\z)"#
        case "bas","vba","vb": comment = #"'[^\r\n]*"#
        case "bat","cmd": comment = #"(?i:\brem\b)[^\r\n]*"#
        case "lsp","lisp": comment = #";[^\r\n]*"#
        case "css": special = #"(?<![-\w])[-\w]+(?=:[^:])|#[\da-fA-F]+"#
        case "swift","c","cpp","cc","h","hpp","ino","js","ts","jsx","tsx","java","cs","json","rs","go","m","mm": break
        default: return nil
        }
        let strings = #""(?:\\.|[^"\\\r\n])*"|'(?:\\.|[^'\\\r\n])*'|`[^`\n]*`"#
        let words = #"(?i:\b(?:let|var|const|func|function|class|struct|enum|import|include|require|echo|public|private|static|void|int|string|bool|if|else|elseif|then|end|do|for|foreach|in|while|return|switch|case|break|continue|new|true|false|null|nil|def|self|this|try|catch|throw|async|await|guard|override|final|protocol|extension|select|from|where|insert|update|delete|as|and|or|not|param|local|dim|sub|fi|done)\b)"#
        let pattern = [comment, strings, words, special, #"\b\d+(?:\.\d+)?\b"#].map { "(" + $0 + ")" }.joined(separator: "|")
        let regex = try? NSRegularExpression(pattern: pattern)
        grammars[language] = regex
        return regex
    }

    func render(into view:NSTextView) {
        guard let e = editor else { return }
        view.isEditable = false
        view.textContainerInset = NSSize(width: 26, height: 24)
        let result = NSMutableAttributedString()
        var fenced = false
        for raw in e.string.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline }) {
            var line = String(raw)
            if line.hasPrefix("```") { fenced.toggle(); continue }
            let level = line.prefix(while: { $0 == "#" }).count
            let heading = !fenced && (1...6).contains(level) && line.dropFirst(level).first == " "
            if heading { line.removeFirst(level + 1) }
            if !fenced && (line.hasPrefix("- ") || line.hasPrefix("* ")) { line = "  •  " + line.dropFirst(2) }
            let part = NSMutableAttributedString(string: line)
            if !fenced, let parsed = try? AttributedString(markdown: line,
                    options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
                part.setAttributedString(NSAttributedString(parsed))
            }
            let full = NSRange(location: 0, length: part.length)
            part.addAttribute(.foregroundColor, value: NSColor.textColor, range: full)
            part.enumerateAttribute(.inlinePresentationIntent, in: full) { value, range, _ in
                let intent = InlinePresentationIntent(rawValue: (value as? NSNumber)?.uintValue ?? 0)
                let size: CGFloat = heading ? CGFloat(30 - level * 2) : 15
                var font = NSFont.systemFont(ofSize: size, weight: heading || intent.contains(.stronglyEmphasized) ? .bold : .regular)
                if intent.contains(.emphasized) { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
                if fenced || intent.contains(.code) { font = .monospacedSystemFont(ofSize: 14, weight: .regular) }
                part.addAttribute(.font, value: font, range: range)
            }
            result.append(part)
            result.append(NSAttributedString(string: "\n"))
        }
        view.textStorage?.setAttributedString(result)
    }
}

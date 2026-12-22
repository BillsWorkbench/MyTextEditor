import AppKit
let start = CFAbsoluteTimeGetCurrent()
final class Editor: NSTextView {
    var starts = [0]
    func indexLines() {
        starts = [0]
        let s = string as NSString
        var i = 0
        while i < s.length {
            i = s.lineRange(for: NSRange(location:i,length:0)).upperBound
            if i < s.length || [10,13].contains(s.character(at:i-1)) { starts.append(i) }
        }
        needsDisplay = true
    }
    override func didChangeText() {
        super.didChangeText()
        indexLines()
        window?.isDocumentEdited = true
    }
    override func draw(_ rect:NSRect) {
        super.draw(rect)
        guard let lm = layoutManager, let tc = textContainer else {return}
        let origin = textContainerOrigin
        let visible = lm.characterRange(forGlyphRange:lm.glyphRange(forBoundingRect:rect.offsetBy(dx:-origin.x,dy:-origin.y),in:tc),actualGlyphRange:nil)
        let attrs:[NSAttributedString.Key:Any] = [.font:NSFont.monospacedDigitSystemFont(ofSize:11,weight:.regular),.foregroundColor:NSColor.secondaryLabelColor]
        for i in starts.indices {
            let p = starts[i]
            if p < visible.location {continue}
            if p > visible.upperBound {break}
            let y = p == textStorage!.length ? lm.extraLineFragmentRect.minY : lm.lineFragmentRect(forGlyphAt:lm.glyphIndexForCharacter(at:p),effectiveRange:nil).minY
            let n = String(i+1) as NSString
            n.draw(at:NSPoint(x:58-n.size(withAttributes:attrs).width,y:y+origin.y+2),withAttributes:attrs)
        }
    }
    @objc func occurrences() {
        let s = string as NSString
        let r = selectedRange()
        guard r.length > 0 else {return}
        let pattern = "(?<!\\w)" + NSRegularExpression.escapedPattern(for:s.substring(with:r)) + "(?!\\w)"
        guard let re = try? NSRegularExpression(pattern:pattern) else {return}
        let hits = re.matches(in:string,range:NSRange(location:0,length:s.length))
        if !hits.isEmpty {selectedRanges = hits.map{NSValue(range:$0.range)}}
    }
    override func insertText(_ value: Any, replacementRange: NSRange) {
        let ranges = selectedRanges
        guard ranges.count > 1, let text = value as? String,
              replacementRange.location == NSNotFound || replacementRange == selectedRange(),
              let storage = textStorage else {
            super.insertText(value, replacementRange:replacementRange)
            return
        }
        guard shouldChangeText(inRanges:ranges, replacementStrings:Array(repeating:text,count:ranges.count)) else {return}
        storage.beginEditing()
        for item in ranges.reversed() {storage.replaceCharacters(in:item.rangeValue,with:text)}
        storage.endEditing()
        var delta = 0
        selectedRanges = ranges.map {
            let r = $0.rangeValue
            delta += text.utf16.count - r.length
            return NSValue(range:NSRange(location:r.upperBound+delta,length:0))
        }
        didChangeText()
    }
    override func insertTab(_ sender:Any?) {
        if selectedRange().length == 0 {insertText("    ",replacementRange:NSRange(location:NSNotFound,length:0))}
        else {lines("    ",false)}
    }
    override func insertBacktab(_ sender:Any?) {lines("    ",true)}
    @objc func comment() {
        let ext = window?.representedURL?.pathExtension.lowercased() ?? ""
        let token = ["ps1","psm1","psd1","py","sh","yaml","yml","bash"].contains(ext) ? "# " : ["sql","lua"].contains(ext) ? "-- " : ["html","md","xml"].contains(ext) ? "<!-- " : ext == "css" ? "/* " : "// "
        lines(token,nil)
    }
    func lines(_ prefix:String,_ remove:Bool?) {
        guard selectedRanges.count == 1 else {NSSound.beep();return}
        let s = string as NSString
        let range = s.lineRange(for:selectedRange())
        let parts = s.substring(with:range).components(separatedBy:"\n")
        let suffix = prefix == "<!-- " ? " -->" : prefix == "/* " ? " */" : ""
        let undo = remove ?? parts.allSatisfy {let t = $0.trimmingCharacters(in:.whitespacesAndNewlines);return t.isEmpty || t.hasPrefix(prefix.trimmingCharacters(in:.whitespaces))}
        let result = parts.map { line -> String in
            let cr = line.hasSuffix("\r") ? "\r" : ""
            let body = String(line.dropLast(cr.count))
            if body.isEmpty {return line}
            if remove != nil {
                if !undo {return prefix+line}
                return String(line.dropFirst(line.first == "\t" ? 1 : line.prefix(4).prefix(while:{$0==" "}).count))
            }
            let indent = body.prefix(while:{$0==" " || $0=="\t"})
            let rest = String(body.dropFirst(indent.count))
            if rest.isEmpty {return line}
            if !undo {return String(indent)+prefix+rest+suffix+cr}
            guard rest.hasPrefix(prefix),rest.hasSuffix(suffix) || suffix.isEmpty else {return line}
            return String(indent)+String(rest.dropFirst(prefix.count).dropLast(suffix.count))+cr
        }.joined(separator:"\n")
        insertText(result,replacementRange:range)
        setSelectedRange(NSRange(location:range.location,length:result.utf16.count))
    }
}
@MainActor final class Controller:NSObject,NSApplicationDelegate,NSWindowDelegate {
    let w = NSWindow(contentRect:NSRect(x:0,y:0,width:940,height:670),styleMask:[.titled,.closable,.resizable,.miniaturizable],backing:.buffered,defer:false)
    let e = Editor(frame:.zero)
    func run() {
        let bar = NSMenu()
        func menu(_ title:String)->NSMenu {
            let m = NSMenu(title:title)
            bar.addItem(withTitle:title,action:nil,keyEquivalent:"").submenu = m
            return m
        }
        func item(_ m:NSMenu,_ title:String,_ key:String,_ action:Selector,_ target:AnyObject? = nil) {
            m.addItem(withTitle:title,action:action,keyEquivalent:key.lowercased()).target = target
            if key != key.lowercased() {m.items.last?.keyEquivalentModifierMask = [.command,.shift]}
        }
        item(menu("MyTextEditor"),"Quit MyTextEditor","q",#selector(NSApplication.terminate(_:)))
        let file = menu("File")
        item(file,"New","n",#selector(newFile),self)
        item(file,"Open…","o",#selector(loadFile),self)
        item(file,"Save","s",#selector(save),self)
        item(file,"Save As…","S",#selector(saveAs),self)
        item(file,"Close","w",#selector(NSWindow.performClose(_:)))
        let edit = menu("Edit")
        for (title,key,action) in [("Undo","z","undo:"),("Redo","Z","redo:"),("Cut","x","cut:"),("Copy","c","copy:"),("Paste","v","paste:"),("Select All","a","selectAll:")] {item(edit,title,key,NSSelectorFromString(action))}
        item(edit,"Find…","f",#selector(NSTextView.performFindPanelAction(_:)))
        edit.items.last?.tag = NSTextFinder.Action.showFindInterface.rawValue
        item(edit,"Select All Occurrences","L",#selector(Editor.occurrences),e)
        item(edit,"Toggle Comment","/",#selector(Editor.comment),e)
        NSApp.mainMenu = bar
        w.delegate = self
        w.isReleasedWhenClosed = false
        let sc = NSScrollView(frame:w.contentView!.bounds)
        sc.autoresizingMask = [.width,.height]
        sc.hasVerticalScroller = true
        w.contentView!.addSubview(sc)
        e.frame = sc.bounds
        e.minSize = sc.bounds.size
        e.maxSize = NSSize(width:CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude)
        e.isVerticallyResizable = true
        e.autoresizingMask = [.width]
        e.textContainer?.widthTracksTextView = true
        e.textContainerInset = NSSize(width:68,height:14)
        e.font = .monospacedSystemFont(ofSize:14,weight:.regular)
        e.isRichText = false
        e.importsGraphics = false
        e.allowsUndo = true
        e.usesFindBar = true
        e.isAutomaticQuoteSubstitutionEnabled = false
        e.isAutomaticDashSubstitutionEnabled = false
        e.isAutomaticTextReplacementEnabled = false
        e.isAutomaticSpellingCorrectionEnabled = false
        sc.documentView = e
        w.title = "Untitled"
        w.center()
        w.makeKeyAndOrderFront(nil)
        w.makeFirstResponder(e)
        NSApp.activate()
        w.displayIfNeeded()
        print("Window setup ms", (CFAbsoluteTimeGetCurrent()-start)*1000)
    }
    func discardOK()->Bool {
        if !w.isDocumentEdited {return true}
        let a = NSAlert()
        a.messageText = "Save changes to \(w.title)?"
        for label in ["Save","Cancel","Discard"] {a.addButton(withTitle:label)}
        switch a.runModal() {
        case .alertFirstButtonReturn: save();return !w.isDocumentEdited
        case .alertThirdButtonReturn:return true
        default:return false
        }
    }
    func windowShouldClose(_ sender:NSWindow)->Bool {discardOK()}
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool {true}
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {discardOK() ? .terminateNow : .terminateCancel}
    func reset(_ text:String,_ url:URL?) {
        e.string = text
        e.indexLines()
        e.undoManager?.removeAllActions()
        e.setSelectedRange(NSRange(location:0,length:0))
        e.scrollToBeginningOfDocument(nil)
        mark(url)
    }
    func mark(_ url:URL?) {
        w.representedURL = url
        w.title = url?.lastPathComponent ?? "Untitled"
        w.isDocumentEdited = false
    }
    @objc func newFile(){if discardOK(){reset("",nil)}}
    @objc func loadFile(){
        guard discardOK() else {return}
        let p = NSOpenPanel()
        if p.runModal() == .OK, let u = p.url {
            do {reset(try String(contentsOf:u,encoding:.utf8),u)}
            catch {NSApp.presentError(error)}
        }
    }
    @objc func save(){if let u = w.representedURL {write(u)} else {saveAs()}}
    @objc func saveAs(){
        let p = NSSavePanel()
        p.nameFieldStringValue = w.representedURL?.lastPathComponent ?? "Untitled.txt"
        if p.runModal() == .OK,let u = p.url {write(u)}
    }
    func write(_ u:URL){
        do {try e.string.write(to:u,atomically:true,encoding:.utf8);mark(u)}
        catch {NSApp.presentError(error)}
    }
}
let app = NSApplication.shared
app.setActivationPolicy(.regular)
app.appearance = NSAppearance(named:.aqua)
let controller = Controller()
app.delegate = controller
controller.run()
if CommandLine.arguments.contains("--test") {
    let e = controller.e
    controller.reset("cat dog cat catch",nil)
    e.setSelectedRange(NSRange(location:0,length:3))
    e.occurrences()
    print("Selections",e.selectedRanges.count)
    e.insertText("fox",replacementRange:NSRange(location:NSNotFound,length:0))
    print(e.string)
    for ext in ["php","ps1"] {
        controller.reset("one\ntwo",URL(fileURLWithPath:"/tmp/test."+ext))
        e.selectAll(nil)
        e.insertTab(nil)
        e.insertBacktab(nil)
        e.comment()
        print(e.string)
        e.comment()
        print(e.string)
    }
    for mb in [1,10,100] {
        let sample = String(repeating:String(repeating:"x",count:99)+"\n",count:mb*10000)
        let t = CFAbsoluteTimeGetCurrent()
        controller.reset(sample,nil)
        controller.w.displayIfNeeded()
        print(mb,"MB ms",(CFAbsoluteTimeGetCurrent()-t)*1000)
    }
} else {app.run()}

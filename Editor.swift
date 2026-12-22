import AppKit
final class Editor: NSTextView, @MainActor NSTextStorageDelegate {
    var onFiles:(([URL])->Void)?
    static func fileURLs(_ board:NSPasteboard)->[URL] {
        board.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL] ?? []
    }
    override func draggingEntered(_ sender:NSDraggingInfo)->NSDragOperation {
        sender.draggingPasteboard.types?.contains(.fileURL)==true ? .copy:super.draggingEntered(sender)
    }
    override func draggingUpdated(_ sender:NSDraggingInfo)->NSDragOperation {
        sender.draggingPasteboard.types?.contains(.fileURL)==true ? .copy:super.draggingUpdated(sender)
    }
    override func prepareForDragOperation(_ sender:NSDraggingInfo)->Bool {
        sender.draggingPasteboard.types?.contains(.fileURL)==true || super.prepareForDragOperation(sender)
    }
    override func performDragOperation(_ sender:NSDraggingInfo)->Bool {
        let files=Self.fileURLs(sender.draggingPasteboard)
        guard !files.isEmpty else{return super.performDragOperation(sender)}
        onFiles?(files)
        return true
    }
    private var secondary=[NSValue]()
    var editRanges:[NSValue] {
        get {
            if secondary.count>1 && secondary.first?.rangeValue==selectedRange() && secondary.last!.rangeValue.upperBound<=textStorage!.length {return secondary}
            return selectedRanges
        }
        set {
            secondary=[]
            guard let first=newValue.first else{return}
            if newValue.count>1 && newValue.contains(where:{$0.rangeValue.length==0}){
                selectedRanges=[first]
                secondary=newValue
            } else {selectedRanges=newValue}
            needsDisplay=true
            onCursors?()
        }
    }
    var onCursors:(()->Void)?
    func clearCursors(){secondary=[];needsDisplay=true}
    var starts = [0]
    var indent: String = "    "
    var language: String = ""
    var matches = [NSRange]()

    func row(_ p: Int) -> Int {
        var low = 0, high = starts.count
        while low < high {
            let mid = low + (high - low) / 2
            if starts[mid] <= p { low = mid + 1 } else { high = mid }
        }
        return max(0, low - 1)
    }

    private func breaks(_ s: NSString, _ range: Range<Int>) -> [Int] {
        var result = [Int]()
        for i in range {
            switch s.character(at: i) {
            case 13 where i + 1 < s.length && s.character(at: i + 1) == 10: continue
            case 10, 13, 0x85, 0x2028, 0x2029: result.append(i + 1)
            default: break
            }
        }
        return result
    }

    func indexLines() {
        let s = string as NSString
        starts = [0] + breaks(s, 0..<s.length)
        needsDisplay = true
    }

    func textStorage(_ storage: NSTextStorage, didProcessEditing mask: NSTextStorageEditActions,
                     range edited: NSRange, changeInLength delta: Int) {
        guard mask.contains(.editedCharacters) else { return }
        clearCursors()
        matches.removeAll()
        // Recheck the preceding CR in case this edit created or split CRLF.
        let from = max(0, edited.location - 1)
        let first = row(from) + 1
        let after = row(edited.upperBound - delta) + 1
        let added = breaks(storage.string as NSString, from..<edited.upperBound)
        if delta != 0 {
            for i in after..<starts.count { starts[i] += delta }
        }
        starts.replaceSubrange(first..<after, with: added)
        needsDisplay = true
    }

    override func didChangeText() {
        super.didChangeText()
        window?.isDocumentEdited = true
    }
    override func draw(_ rect:NSRect){
        super.draw(rect)
        guard editRanges.count>1,let lm=layoutManager,let tc=textContainer else{return}
        let visible=lm.characterRange(forGlyphRange:lm.glyphRange(forBoundingRect:visibleRect.offsetBy(dx:-textContainerOrigin.x,dy:-textContainerOrigin.y),in:tc),actualGlyphRange:nil)
        NSColor.systemBlue.setFill()
        for v in editRanges {
            let x=v.rangeValue.upperBound
            if x<visible.location || x>visible.upperBound {continue}
            let box=firstRect(forCharacterRange:NSRange(location:x,length:0),actualRange:nil)
            if let w=window,box.height>0 {
                let local=convert(w.convertFromScreen(box),from:nil)
                NSRect(x:local.minX,y:local.minY,width:1.6,height:local.height).fill()
            }
        }
    }
    func refreshMatches() {
        matches.removeAll()
        let s = string as NSString
        let r = selectedRange()
        guard r.length > 0, r.location != NSNotFound, r.upperBound <= s.length else {return}
        // AppKit may select a whitespace run when opening the contextual menu.
        let selection = s.substring(with:r)
        guard selection.unicodeScalars.contains(where: {
            !$0.properties.isWhitespace && !$0.properties.isDefaultIgnorableCodePoint && !CharacterSet.controlCharacters.contains($0)
        }) else {return}
        let pattern = "(?<!\\w)" + NSRegularExpression.escapedPattern(for:selection) + "(?!\\w)"
        guard let re = try? NSRegularExpression(pattern:pattern) else {return}
        let hits = re.matches(in:string,range:NSRange(location:0,length:s.length))
        matches = hits.map { $0.range }
    }
    @objc func occurrences() {
        refreshMatches()
        if !matches.isEmpty { editRanges = matches.map { NSValue(range: $0) } }
    }
    override func insertText(_ value: Any, replacementRange: NSRange) {
        let ranges = editRanges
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
        didChangeText()
        editRanges = ranges.map {
            let r = $0.rangeValue
            delta += text.utf16.count - r.length
            return NSValue(range:NSRange(location:r.upperBound+delta,length:0))
        }
    }
    override func insertTab(_ sender: Any?) {
        if editRanges.allSatisfy({ $0.rangeValue.length == 0 }) {
            insertText(indent, replacementRange: NSRange(location: NSNotFound, length: 0))
        } else { lines(false) }
    }
    override func insertBacktab(_ sender: Any?) { lines(true) }
    @objc func comment() { lines(nil) }

    private var ext: String {
        (language.isEmpty ? window?.representedURL?.pathExtension ?? "" : language).lowercased()
    }

    private func syntax(at p: Int) -> String {
        guard ["php","php3","php4","php5","php7","php8","phtml","phps"].contains(ext) else { return ext }
        let s = string as NSString
        let prefix = NSRange(location: 0, length: p)
        let open = s.range(of: "<?", options: .backwards, range: prefix)
        let close = s.range(of: "?>", options: .backwards, range: prefix)
        return open.location != NSNotFound && (close.location == NSNotFound || open.location > close.location) ? "php" : "html"
    }

    private func tokens(_ lang: String, block: Bool = false) -> (String, String)? {
        switch lang {
        case "htm","html","xml","md","markdown","svg","xhtml": return ("<!--","-->")
        case "css": return ("/*","*/")
        case "ps1","psm1","psd1","powershell": return block ? ("<#","#>") : ("#","")
        case "lua": return block ? ("--[[","]]") : ("--","")
        case "sql": return block ? ("/*","*/") : ("--","")
        case "py","pyw","sh","bash","zsh","yaml","yml","rb","pl","toml","fish","r":
            return block ? nil : ("#","")
        case "bas","vb","vba","vbs","cls","frm": return block ? nil : ("'","")
        case "lsp","lisp","ini": return block ? nil : (";","")
        case "bat","cmd": return block ? nil : ("REM","")
        case "json": return nil
        default: return block ? ("/*","*/") : ("//","")
        }
    }

    private func lines(_ remove: Bool?) {
        guard editRanges.count == 1 else { NSSound.beep(); return }
        let s = string as NSString
        let selection = selectedRange()
        let first = row(selection.location)
        let last = row(max(selection.location, selection.upperBound - 1))
        let range = NSUnionRange(span(first), span(last))
        var edits: [(NSRange, String, String?)] = []
        var lang = syntax(at: range.location)
        let mixed = lang == "html" && (ext.hasPrefix("php") || ext == "phtml") || lang == "php"
        for i in first...last {
            let line = span(i)
            let body = s.substring(with: line)
            if let remove {
                let width = indent == "\t" ? 4 : indent.count
                let n = body.first == "\t" ? 1 : body.prefix(width).prefix { $0 == " " }.count
                edits.append((line, remove ? String(body.dropFirst(n)) : indent + body, nil))
                continue
            }
            var part = line
            if mixed {
                let open = s.range(of: "<?", range: line)
                let close = s.range(of: "?>", range: line)
                if open.location != NSNotFound {
                    lang = "php"
                    let tag = s.range(of: #"<\?(?:php|=)?"#, options: [.regularExpression,.caseInsensitive], range: line)
                    part = NSRange(location: tag.upperBound, length: line.upperBound - tag.upperBound)
                }
                if close.location != NSNotFound {
                    lang = "html"
                    if close.location < part.location { continue }
                    part.length = close.location - part.location
                }
            }
            let raw = s.substring(with: part)
            let rest = raw.trimmingCharacters(in: .whitespaces)
            if rest.isEmpty { continue }
            let target = s.range(of: rest, options: .literal, range: part)
            let mode = mixed && part != line ? "php" : lang
            guard let (token, right) = tokens(mode) else { NSSound.beep(); return }
            let left = mode == "php" && rest.hasPrefix("#") ? "#" : token
            let wrapped = left + " " + rest + (right.isEmpty ? "" : " " + right)
            var stripped: String?
            if rest.hasPrefix(left) && (right.isEmpty || rest.hasSuffix(right)) && rest.count >= left.count + right.count {
                var inner = rest.dropFirst(left.count).dropLast(right.count)
                if inner.first == " " { inner = inner.dropFirst() }
                if !right.isEmpty && inner.last == " " { inner = inner.dropLast() }
                stripped = String(inner)
            }
            edits.append((target, wrapped, stripped))
        }
        guard !edits.isEmpty else { return }
        let undo = edits.allSatisfy { $0.2 != nil }
        let result = NSMutableString(string: s.substring(with: range))
        for (target, wrapped, stripped) in edits.reversed() {
            let local = NSRange(location: target.location - range.location, length: target.length)
            result.replaceCharacters(in: local, with: undo ? stripped ?? wrapped : wrapped)
        }
        insertText(result as String, replacementRange: range)
        setSelectedRange(NSRange(location: range.location, length: result.length))
    }

    let pairs=["(":")","[":"]","{":"}","\"":"\"","'":"'","`":"`"]
    override func keyDown(with event:NSEvent){
        let key=event.characters ?? ""
        let r=selectedRange(),s=string as NSString
        if editRanges.count>1 && event.modifierFlags.intersection([.command,.control,.option]).isEmpty {
            if event.keyCode==123 || event.keyCode==124 {
                let right=event.keyCode==124
                editRanges=editRanges.map {
                    let range=$0.rangeValue
                    var x=right ? range.upperBound:range.location
                    if range.length==0 {
                        if right && x<s.length {x=s.rangeOfComposedCharacterSequence(at:x).upperBound}
                        if !right && x>0 {x=s.rangeOfComposedCharacterSequence(at:x-1).location}
                    }
                    return NSValue(range:NSRange(location:x,length:0))
                }
                needsDisplay=true
                return
            }
            if event.keyCode==51 || event.keyCode==117 {
                let back=event.keyCode==51
                let spans=editRanges.map { v -> NSValue in
                    let a=v.rangeValue
                    if a.length>0 {return v}
                    let x=a.location-(back ? 1:0)
                    return x>=0 && x<s.length ? NSValue(range:s.rangeOfComposedCharacterSequence(at:x)):v
                }
                editRanges=spans
                insertText("",replacementRange:NSRange(location:NSNotFound,length:0))
                return
            }
            if let scalar=key.unicodeScalars.first,scalar.value>=32,scalar.value<0xf700 || scalar.value>0xf8ff {
                insertText(key,replacementRange:NSRange(location:NSNotFound,length:0))
                return
            }
        }
        if event.keyCode==53 && editRanges.count>1 {editRanges=[NSValue(range:r)];return}
        if editRanges.count==1 && event.modifierFlags.intersection([.command,.control,.option]).isEmpty {
            if r.length==0 && r.location<s.length && pairs.values.contains(key) && s.substring(with:NSRange(location:r.location,length:1))==key {
                setSelectedRange(NSRange(location:r.location+1,length:0));return
            }
            if key=="'",r.length==0 {
                let start=starts[row(r.location)]
                let prefix=s.substring(with:NSRange(location:start,length:r.location-start))
                let opener=prefix.last.map{$0.isWhitespace || "=([{,:;!&|+*<>?".contains($0)} ?? true
                let inside=prefix.filter{$0=="'"}.count % 2 == 1
                if !opener || inside {
                    insertText(key,replacementRange:r)
                    return
                }
            }
            if let end=pairs[key] {
                insertText(key+s.substring(with:r)+end,replacementRange:r)
                setSelectedRange(NSRange(location:r.location+1,length:r.length));return
            }
        }
        if !event.modifierFlags.contains(.command) {clearCursors()}
        super.keyDown(with:event)
    }
    override func deleteBackward(_ sender:Any?){
        let r=selectedRange(),s=string as NSString
        if editRanges.count==1 && r.length==0 && r.location>0 && r.location<s.length &&
            pairs[s.substring(with:NSRange(location:r.location-1,length:1))]==s.substring(with:NSRange(location:r.location,length:1)){
            insertText("",replacementRange:NSRange(location:r.location-1,length:2));return
        }
        super.deleteBackward(sender)
    }
    override func insertNewline(_ sender:Any?){
        let r=selectedRange(),s=string as NSString
        let before=s.substring(with:NSRange(location:starts[row(r.location)],length:r.location-starts[row(r.location)]))
        let pad=String(before.prefix{$0==" " || $0=="\t"})
        var head="\n"+pad,tail=""
        if let c=before.last,"{[(".contains(c){
            head+=indent
            if r.upperBound<s.length && pairs[String(c)]==s.substring(with:NSRange(location:r.upperBound,length:1)){tail="\n"+pad}
        } else if ["md","markdown"].contains(ext),let m=before.range(of:#"^\s*(?:[-*+]|\d+\.)\s+"#,options:.regularExpression){
            let marker=String(before[m]).trimmingCharacters(in:.whitespaces)
            if let n=Int(marker.dropLast()),n<Int.max {head+="\(n+1). "} else {head+=marker+" "}
        }
        insertText(head+tail,replacementRange:NSRange(location:NSNotFound,length:0))
        if !tail.isEmpty && editRanges.count==1 {setSelectedRange(NSRange(location:r.location+head.utf16.count,length:0))}
    }
    func span(_ i:Int)->NSRange{
        let a = starts[i]
        var b = i+1 < starts.count ? starts[i+1]-1 : textStorage!.length
        if i+1 < starts.count && b > a {
            let source = string as NSString
            if source.character(at: b) == 10 && source.character(at: b-1) == 13 { b -= 1 }
        }
        return NSRange(location:a,length:max(0,b-a))
    }
    override func mouseDown(with event:NSEvent){
        guard event.modifierFlags.contains(.option),let w=window else {clearCursors();super.mouseDown(with:event);onCursors?();return}
        w.makeFirstResponder(self)
        let a=characterIndexForInsertion(at:convert(event.locationInWindow,from:nil))
        let i=row(a),col=a-starts[i]
        var dragged=false
        while let ev=w.nextEvent(matching:[.leftMouseDragged,.leftMouseUp]){
            if ev.type == .leftMouseUp {break}
            dragged=true
            _=autoscroll(with:ev)
            let b=characterIndexForInsertion(at:convert(ev.locationInWindow,from:nil))
            let j=row(b),c=b-starts[j]
            editRanges=(min(i,j)...max(i,j)).map{
                let line=span($0)
                let x=min(line.length,min(c,col)),y=min(line.length,max(c,col))
                return NSValue(range:NSRange(location:line.location+x,length:y-x))
            }
        }
        if !dragged {addCursor(NSRange(location:a,length:0))}
    }
    func addCursor(_ r:NSRange){
        var all=editRanges.map{$0.rangeValue}
        guard !all.contains(where:{$0.location<=r.upperBound && r.location<=$0.upperBound}) else{return}
        all.append(r)
        editRanges=all.sorted{$0.location<$1.location}.map{NSValue(range:$0)}
        scrollRangeToVisible(r)
    }
    @objc func command(_ item:NSMenuItem){
        let r=selectedRange(),s=string as NSString
        let i=row(r.location),j=row(max(r.location,r.upperBound-1))
        switch item.tag {
        case 1:
            if r.length==0 {selectWord(nil);return}
            let end=editRanges.last!.rangeValue.upperBound
            let hit=s.range(of:s.substring(with:r),options:[],range:NSRange(location:end,length:s.length-end))
            if hit.location != NSNotFound {addCursor(hit)}
        case 2,3:
            let p=(item.tag==2 ? editRanges.first! : editRanges.last!).rangeValue.location
            let k=row(p)+(item.tag==2 ? -1 : 1)
            if starts.indices.contains(k){addCursor(NSRange(location:starts[k]+min(span(k).length,p-starts[row(p)]),length:0))}
        case 4:
            let text=s.substring(with:r)
            guard let pair = tokens(syntax(at: r.location), block: true) else { NSSound.beep(); return }
            let updated=text.hasPrefix(pair.0) && text.hasSuffix(pair.1) ? String(text.dropFirst(pair.0.count).dropLast(pair.1.count)) : pair.0+text+pair.1
            insertText(updated,replacementRange:r)
            setSelectedRange(NSRange(location:r.location,length:updated.utf16.count))
        default:
            let block=NSUnionRange(span(i),span(j)),text=s.substring(with:block)
            let separator = i+1 < starts.count ? s.substring(with: NSRange(location: span(i).upperBound, length: starts[i+1]-span(i).upperBound)) : (i > 0 ? s.substring(with: NSRange(location: span(i-1).upperBound, length: starts[i]-span(i-1).upperBound)) : "\n")
            var target=block,new=text,pos=block.location
            switch item.tag {
            case 5:new=text+separator+text;pos+=block.length+separator.utf16.count
            case 6:
                if j+1 < starts.count { target.length = starts[j+1] - target.location }
                else if i > 0 { target = NSRange(location: span(i-1).upperBound, length: block.upperBound - span(i-1).upperBound) }
                insertText("",replacementRange:target);return
            case 7 where i>0:target=NSUnionRange(block,span(i-1));new=text+s.substring(with:NSRange(location:span(i-1).upperBound,length:starts[i]-span(i-1).upperBound))+s.substring(with:span(i-1));pos=target.location
            case 8 where j+1<starts.count:target=NSUnionRange(block,span(j+1));new=s.substring(with:span(j+1))+s.substring(with:NSRange(location:block.upperBound,length:starts[j+1]-block.upperBound))+text;pos+=span(j+1).upperBound-block.upperBound
            default:return
            }
            insertText(new,replacementRange:target)
            setSelectedRange(NSRange(location:pos,length:block.length))
        }
    }
}

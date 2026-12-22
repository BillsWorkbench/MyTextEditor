import AppKit
let started=CFAbsoluteTimeGetCurrent()
struct Draft:Codable {
    var url:URL?
    var text:String?
    var encoding:UInt=String.Encoding.utf8.rawValue
    var newline="\n"
    var stamp:Date?
    var pos=0
    var pinned:Bool?,preview:Bool?,y:Double?
}
func stamp(_ url:URL?)->Date? {try? url?.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate}
@MainActor final class Page {
    var pinned=false,previewing=false
    var dismissed:Date?
    var counts="",revision=0
    var shortName:String {
        guard url==nil else{return name}
        let first=String(e.string.prefix(36).prefix{!$0.isNewline}).trimmingCharacters(in:.whitespaces)
        return first.isEmpty ? name:first
    }
    let e=Editor(frame:.zero),sc=NSScrollView(),undo=UndoManager()
    lazy var tools=TextTools(e)
    lazy var decor=Decoration(e)
    var url:URL?,date:Date?,dirty=false
    var name:String {url?.lastPathComponent ?? "Untitled"}
    func draft()->Draft {
        Draft(url:url,text:dirty || url==nil ? e.string:nil,encoding:tools.encoding.rawValue,newline:tools.newline,stamp:date,pos:e.selectedRange().location,pinned:pinned,preview:previewing,y:sc.contentView.bounds.minY)
    }
    init(){
        sc.frame=NSRect(x:0,y:0,width:760,height:540)
        sc.autoresizingMask = [.width,.height]
        sc.hasVerticalScroller = true
        e.frame = sc.bounds
        e.minSize = NSSize(width:0,height:10)
        e.maxSize = NSSize(width:CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude)
        e.isVerticallyResizable = true
        e.autoresizingMask = [.width]
        e.textContainer?.widthTracksTextView = true
        e.textContainerInset = NSSize(width:14,height:14)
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
        e.textStorage?.delegate=e
        e.layoutManager?.allowsNonContiguousLayout=true
        sc.contentView.postsBoundsChangedNotifications=true
    }
}
@MainActor final class Controller:NSObject,NSApplicationDelegate,NSWindowDelegate,NSTextViewDelegate {
    let w=NSWindow(contentRect:NSRect(x:0,y:0,width:1070,height:720),styleMask:[.titled,.closable,.resizable,.miniaturizable],backing:.buffered,defer:false)
    let gutter=Gutter(),preview=NSTextView.scrollableTextView()
    let sidebar=Sidebar(frame:.zero),tabs=NSStackView(),strip=NSScrollView(),host=NSView(),status=NSTextField(labelWithString:"")
    var pages=[Page](),closed=[Draft]()
    var p:Page!
    var e:Editor {p.e}
    let prefs=UserDefaults.standard
    var session:URL {FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("MyTextEditor/session.json")}
    var recent:[String] {get{prefs.stringArray(forKey:"recent") ?? []} set{prefs.set(newValue,forKey:"recent")}}
    let sideHandle=Divider(),splitHandle=Divider(),extras=Extras(),search=SearchWindows()
    var checking=false,syncing=false
    var wrap:Bool {!prefs.bool(forKey:"nowrap")}
    private var ready=false
    private var pending=[URL]()
    func application(_ application:NSApplication,open urls:[URL]){
        receive(urls)
    }
    @objc func openSelection(_ board:NSPasteboard,userData:String?,error:AutoreleasingUnsafeMutablePointer<NSString?>){
        receive(Editor.fileURLs(board))
    }
    func receive(_ urls:[URL]){
        guard ready else {pending.append(contentsOf:urls);return}
        for url in urls where url.isFileURL {
            let file=url.standardizedFileURL
            var directory:ObjCBool=false
            if FileManager.default.fileExists(atPath:file.path,isDirectory:&directory),directory.boolValue {
                pin(file)
            } else {open(file)}
        }
        w.makeKeyAndOrderFront(nil)
        w.makeFirstResponder(e)
        NSApp.activate()
    }
    func applicationDidFinishLaunching(_ notification:Notification){
        prefs.register(defaults:["size":14,"spaces":4])
        w.delegate=self
        w.minSize=NSSize(width:660,height:340)
        w.isReleasedWhenClosed=false
        w.center()
        w.setFrameAutosaveName("Editor")
        tabs.orientation = .horizontal
        tabs.spacing=3
        strip.documentView=tabs
        strip.drawsBackground=false
        strip.hasHorizontalScroller=true
        strip.scrollerStyle = .overlay
        strip.autohidesScrollers=true
        status.font = .monospacedDigitSystemFont(ofSize:12,weight:.medium)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingTail
        sidebar.isOpen={[weak self] url in self?.pages.contains{$0.url==url} == true}
        sidebar.onOpen={[weak self] u in self?.open(u)}
        for v in [strip,host,status,sidebar] as [NSView] {w.contentView!.addSubview(v)}
        host.addSubview(gutter)
        host.addSubview(preview)
        preview.isHidden=true
        preview.hasVerticalScroller=true
        preview.borderType = .lineBorder
        setupWorkspace()
        sidebar.pinned=prefs.url(forKey:"projectFolder")
        layout()
        let readSession:(URL)->[Draft]? = {url in
            guard let data=try? Data(contentsOf:url) else{return nil}
            return try? JSONDecoder().decode([Draft].self,from:data)
        }
        if !prefs.bool(forKey:"forget"),let list=readSession(session) ?? readSession(session.appendingPathExtension("backup")) {
            for d in list {restore(d)}
        }
        if pages.isEmpty {newFile()}
        else {show(pages[min(pages.count-1,max(0,prefs.integer(forKey:"active")))])}
        ready=true
        NSApp.servicesProvider=self
        if !pending.isEmpty {receive(pending);pending.removeAll()}
        w.makeKeyAndOrderFront(nil)
        NSApp.activate()
        w.displayIfNeeded()
        let ms=Int((CFAbsoluteTimeGetCurrent()-started)*1000)
        prefs.set(ms,forKey:"lastSetup")
        print("Setup ms",ms)
    }
    func layout(){
        let b=w.contentView!.bounds
        let side:CGFloat=prefs.bool(forKey:"hideTree") ? 0:min(b.width-380,max(140,prefs.double(forKey:"sidebarWidth")==0 ? 232:prefs.double(forKey:"sidebarWidth")))
        sideHandle.frame=NSRect(x:side-3,y:0,width:7,height:b.height)
        sideHandle.isHidden=side==0
        sidebar.isHidden=side==0
        if side>0 {sidebar.frame=NSRect(x:0,y:0,width:side,height:b.height)}
        strip.frame=NSRect(x:side+8,y:b.height-36,width:b.width-side-16,height:34)
        status.frame=NSRect(x:side+14,y:5,width:b.width-side-20,height:18)
        host.frame=NSRect(x:side,y:28,width:b.width-side,height:b.height-66)
        if p != nil {configure()}
    }
    func windowDidResize(_ n:Notification){layout()}
    func configure(){
        let total=host.bounds.width
        let ratio=prefs.double(forKey:"fraction")
        let split=p.previewing ? min(total-150,max(210,floor(total*(ratio==0 ? 0.52:ratio)))):total
        splitHandle.isHidden = !p.previewing
        splitHandle.frame=NSRect(x:split-3,y:0,width:7,height:host.bounds.height)

        let h=host.bounds.height
        preview.isHidden = !p.previewing
        if p.previewing {preview.frame=NSRect(x:split,y:0,width:total-split,height:h)}
        gutter.editor=e
        gutter.isHidden=["md","markdown","mdown","mkd","mkdn","mdx"].contains(e.language)
        let margin:CGFloat=gutter.isHidden ? 0:58
        gutter.frame=NSRect(x:0,y:0,width:margin,height:h)
        gutter.needsDisplay=true
        p.sc.frame=NSRect(x:margin,y:0,width:split-margin,height:h)
        e.minSize = .zero
        p.sc.hasHorizontalScroller = !wrap
        e.isHorizontallyResizable = !wrap
        e.autoresizingMask=wrap ? [.width]:[]
        e.textContainer?.widthTracksTextView=wrap
        let width=max(100,p.sc.contentSize.width)
        e.setFrameSize(NSSize(width:width,height:max(e.frame.height,host.bounds.height)))
        e.textContainer?.containerSize=NSSize(width:wrap ? width-28:10000000,height:100000000)
        e.sizeToFit()
        e.minSize=NSSize(width:width,height:host.bounds.height)
    }
    var lastTabName=""
    func buttons(){
        lastTabName=p.shortName
        sidebar.edited=Set(pages.compactMap{$0.dirty ? $0.url?.standardizedFileURL:nil})
        for v in tabs.arrangedSubviews {tabs.removeArrangedSubview(v);v.removeFromSuperview()}
        var x:CGFloat=0,selected=NSRect.zero
        for (i,page) in pages.enumerated(){
            let b=NSButton(title:(page.pinned ? "◆ ":"")+(page.dirty ? "●  ":"")+page.shortName,target:self,action:#selector(choose(_:)))
            b.bezelStyle = .rounded
            b.tag=i
            b.toolTip=page.url?.path
            b.menu=tabMenu(page)
            if page===p {b.bezelColor = .systemBlue}
            b.sizeToFit()
            let close=NSButton(title:"×",target:self,action:#selector(closeNamed(_:)))
            close.isBordered=false
            close.font = .systemFont(ofSize:17,weight:.medium)
            close.tag=i
            close.toolTip="Close "+page.name
            close.setAccessibilityLabel("Close "+page.name)
            let group=NSStackView(views:[b,close])
            group.spacing=0
            group.edgeInsets=NSEdgeInsets(top:1,left:7,bottom:1,right:8)
            group.wantsLayer=true
            group.layer?.cornerRadius=11
            let active=page===p
            group.layer?.backgroundColor=(active ? NSColor.systemBlue:NSColor.controlColor).cgColor
            b.isBordered=false
            b.contentTintColor=active ? .white:.labelColor
            close.contentTintColor=b.contentTintColor
            let width=group.fittingSize.width
            if page===p {selected=NSRect(x:x,y:0,width:width,height:28)}
            x+=width+3
            tabs.addArrangedSubview(group)
        }
        tabs.frame=NSRect(x:0,y:0,width:x,height:30)
        tabs.scrollToVisible(selected)
        w.title=p.name
        w.representedURL=p.url
        w.isDocumentEdited=p.dirty
    }
    @objc func closeNamed(_ sender:NSButton){
        guard pages.indices.contains(sender.tag) else{return}
        let original=p
        show(pages[sender.tag])
        closeTab()
        if let original,pages.contains(where:{$0===original}) {show(original)}
    }
    @objc func openFolder(){
        let panel=NSOpenPanel()
        panel.canChooseDirectories=true
        panel.canChooseFiles=false
        panel.prompt="Open Folder"
        guard panel.runModal() == .OK,let folder=panel.url else{return}
        pin(folder)
    }
    func pin(_ folder:URL){
        prefs.set(folder,forKey:"projectFolder")
        prefs.set(false,forKey:"hideTree")
        sidebar.pinned=folder
        sidebar.follow(p.url)
        layout()
    }
    @objc func followFile(){
        prefs.removeObject(forKey:"projectFolder")
        sidebar.pinned=nil
        sidebar.follow(p.url)
    }
    @objc func renderPreview(){
        guard p.previewing,let view=preview.documentView as? NSTextView else{return}
        let pos=preview.contentView.bounds.origin
        p.decor.render(into:view)
        preview.contentView.scroll(to:pos)
        sync(p.sc,preview)
        preview.reflectScrolledClipView(preview.contentView)
    }
    @objc func choose(_ sender:NSButton){show(pages[sender.tag])}
    func show(_ page:Page){
        if let old=p,old !== page {remember(old)}
        p?.sc.removeFromSuperview()
        p=page
        page.decor.togglePreview={[weak self] in
            guard let self else{return}
            self.p.previewing.toggle()
            self.schedule()
            self.configure()
            self.renderPreview()
            self.w.makeFirstResponder(self.e)
        }
        host.addSubview(p.sc,positioned:.below,relativeTo:splitHandle)
        configure()
        buttons()
        menus()
        sidebar.follow(p.url)
        renderPreview()
        if page.counts.isEmpty {countText()}
        w.makeFirstResponder(e)
        refresh()
        schedule()
    }
    func undoManager(for view:NSTextView)->UndoManager? {pages.first{$0.e===view}?.undo}
    func restore(_ d:Draft){
        if d.text==nil,let u=d.url {
            if u.path.hasPrefix("/Volumes/") || u.path.hasPrefix("/Network/") {
                Task {
                    let loaded=await Task.detached(priority:.utility){Self.readFile(u)}.value
                    guard var loaded,!pages.contains(where:{$0.url==u}) else{return}
                    let active=p
                    loaded.pos=d.pos;loaded.y=d.y;loaded.preview=d.preview;loaded.pinned=d.pinned
                    restore(loaded)
                    p.dirty=false
                    if let active {show(active)}
                }
            } else {
                open(u)
                if let page=p,page.url==u {position(page,d)}
            }
            return
        }
        let page=Page()
        pages.append(page)
        page.url=d.url
        page.date=d.stamp
        page.dirty = !(d.text ?? "").isEmpty || d.url != nil
        page.tools.encoding=String.Encoding(rawValue:d.encoding)
        page.tools.newline=d.newline
        page.e.language=d.url?.pathExtension.lowercased() ?? ""
        page.e.string=d.text ?? ""
        page.e.font = .monospacedSystemFont(ofSize:CGFloat(prefs.integer(forKey:"size")),weight:.regular)
        page.e.setSelectedRange(NSRange(location:min(d.pos,page.e.textStorage!.length),length:0))
        detect(page)
        page.e.delegate=self
        page.e.onFiles={[weak self] urls in self?.receive(urls)}
        page.e.registerForDraggedTypes([.fileURL,.string])
        page.e.onCursors={[weak self] in self?.refresh()}
        page.tools.onChange={[weak self,weak page] in
            guard let self,let page else{return}
            page.dirty=true
            if page===self.p {self.buttons();self.refresh()}
            self.schedule()
        }
        NotificationCenter.default.addObserver(self,selector:#selector(scrolled),name:NSView.boundsDidChangeNotification,object:page.sc.contentView)
        show(page)
        if d.preview==true || d.y != nil || d.pinned==true {position(page,d)}
    }
    func detect(_ page:Page){
        var indent=String(repeating:" ",count:prefs.integer(forKey:"spaces"))
        if indent.isEmpty {indent="\t"}
        for line in page.e.string.prefix(4096).split(separator:"\n") {
            if line.hasPrefix("\t"){indent="\t";break}
            let count=line.prefix{$0==" "}.count
            if [2,4,8].contains(count){indent=String(repeating:" ",count:count);break}
        }
        page.tools.indent=indent
        page.e.indent=indent
    }
    @objc func newFile(){restore(Draft(text:""))}
    @objc func loadFile(){
        let a=NSOpenPanel();a.allowsMultipleSelection=true
        if a.runModal() == .OK {for u in a.urls {open(u)}}
    }
    func open(_ u:URL,reload:Bool=false){
        if !reload,let page=pages.first(where:{$0.url?.standardizedFileURL.path==u.standardizedFileURL.path}) {show(page);return}
        guard var draft=Self.readFile(u),let text=draft.text else{return}
        recent=Array(([u.path]+recent.filter{$0 != u.path}).prefix(12))
        if reload {
            let prior=p.draft()
            p.e.string=text
            p.undo.removeAllActions()
            p.tools.encoding=String.Encoding(rawValue:draft.encoding)
            p.tools.newline=draft.newline
            p.date=draft.stamp
            p.dismissed=nil
            p.revision+=1
            detect(p);position(p,prior);countText()
        } else {
            if let location=prefs.dictionary(forKey:"locations")?[u.path] as? [Double],location.count==3 {
                draft.pos=Int(location[0]);draft.y=location[1];draft.preview=location[2]==1
            }
            restore(draft)
        }
        p.dirty=false;buttons();refresh();schedule()
    }
    nonisolated static func readFile(_ u:URL)->Draft? {
        do {
            let data=try Data(contentsOf:u)
            var enc=String.Encoding.utf8
            if data.starts(with:[255,254]) || data.starts(with:[254,255]) {enc = .utf16}
            else if data.contains(0){throw CocoaError(.fileReadCorruptFile)}
            if String(data:data,encoding:enc)==nil {enc = .windowsCP1252}
            guard let raw=String(data:data,encoding:enc) else {throw CocoaError(.fileReadInapplicableStringEncoding)}
            let ending=raw.contains("\r\n") ? "\r\n" : raw.contains("\r") ? "\r":"\n"
            let text=raw.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n")
            return Draft(url:u,text:text,encoding:enc.rawValue,newline:ending,stamp:stamp(u))
        }catch{return nil}
    }
    @objc func save(){if let u=p.url {write(u)} else {saveAs()}}
    @objc func saveAll(){
        guard let original=p else{return}
        for page in pages where page.dirty {
            show(page)
            save()
            if page.dirty {snapshot();return}
        }
        show(original)
        snapshot()
    }
    @objc func saveAs(){
        let a=NSSavePanel();a.nameFieldStringValue=p.url?.lastPathComponent ?? "Untitled.txt"
        if a.runModal() == .OK,let u=a.url {write(u)}
    }
    func ask(_ message:String,_ choices:[String])->Int{
        let a=NSAlert();a.messageText=message
        for choice in choices {a.addButton(withTitle:choice)}
        return a.runModal().rawValue-1000
    }
    func write(_ u:URL){
        if pages.contains(where:{$0 !== p && $0.url==u}) {_=ask("This file is already open in another tab.",["OK"]);return}
        if u==p.url && stamp(u) != p.date && ask("The file changed on disk. Overwrite it?",["Cancel","Overwrite"]) != 1 {return}
        do {
            let value=e.string.replacingOccurrences(of:"\n",with:p.tools.newline)
            guard let data=value.data(using:p.tools.encoding) else {throw CocoaError(.fileWriteInapplicableStringEncoding)}
            try data.write(to:u,options:.atomic)
            p.url=u;p.date=stamp(u);p.dismissed=nil;p.dirty=false;e.language=u.pathExtension.lowercased()
            recent=Array(([u.path]+recent.filter{$0 != u.path}).prefix(12))
            show(p)
        }catch {NSApp.presentError(error)}
    }
    func applicationDidBecomeActive(_ n:Notification){checkDisk()}
    func schedule(){
        NSObject.cancelPreviousPerformRequests(withTarget:self,selector:#selector(snapshot),object:nil)
        perform(#selector(snapshot),with:nil,afterDelay:0.8)
    }
    @objc func snapshot(){
        do{
            try FileManager.default.createDirectory(at:session.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            let list=prefs.bool(forKey:"forget") ? [] : pages.map{$0.draft()}
            let backup=session.appendingPathExtension("backup")
            if prefs.bool(forKey:"forget") {try? FileManager.default.removeItem(at:backup)}
            else if let previous=try? Data(contentsOf:session),(try? JSONDecoder().decode([Draft].self,from:previous)) != nil {
                try? previous.write(to:backup,options:.atomic)
            }
            try JSONEncoder().encode(list).write(to:session,options:.atomic)
            prefs.set(pages.firstIndex{$0===p} ?? 0,forKey:"active")
        }catch{status.stringValue="Session backup failed • "+error.localizedDescription}
    }
    func canClose()->Bool{
        if !p.dirty {return true}
        switch ask("Save changes to \(p.name)?",["Save","Cancel","Discard"]){
        case 0:save();return !p.dirty
        case 2:return true
        default:return false
        }
    }
    @objc func closeAll(){
        closeAllTabs { self.canClose() }
    }
    func closeAllTabs(keeping:Page?=nil,confirm:()->Bool){
        let targets=pages.filter{!$0.pinned && $0 !== keeping}
        for page in targets where page.dirty {
            show(page)
            guard confirm() else{return}
        }
        for page in targets {
            remember(page)
            if !page.dirty && page.url != nil {closed.append(page.draft())}
        }
        pages.removeAll{!$0.pinned && $0 !== keeping}
        if let next=keeping ?? pages.first {show(next)} else {newFile()}
        snapshot()
    }
    @objc func closeTab(){
        guard canClose(),let i=pages.firstIndex(where:{$0===p}) else{return}
        remember(p)
        if !p.dirty {closed.append(p.draft())}
        pages.remove(at:i)
        if pages.isEmpty {newFile()}else{show(pages[min(i,pages.count-1)])}
        snapshot()
    }
    @objc func reopen(){if let d=closed.popLast(){restore(d)}}
    func windowShouldClose(_ sender:NSWindow)->Bool {NSApp.terminate(nil);return false}
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply{
        if prefs.bool(forKey:"forget"){
            for page in pages where page.dirty {show(page);if !canClose(){return .terminateCancel}}
        }
        snapshot()
        return status.stringValue.hasPrefix("Session backup failed") && pages.contains{$0.dirty} ? .terminateCancel:.terminateNow
    }
    func textDidChange(_ n:Notification){
        guard let view=n.object as? Editor,let page=pages.first(where:{$0.e===view}) else{return}
        if page===p && page.previewing {
            NSObject.cancelPreviousPerformRequests(withTarget:self,selector:#selector(renderPreview),object:nil)
            perform(#selector(renderPreview),with:nil,afterDelay:0.16)
        }
        page.revision+=1
        page.counts=""
        NSObject.cancelPreviousPerformRequests(withTarget:self,selector:#selector(countText),object:nil)
        perform(#selector(countText),with:nil,afterDelay:0.3)
        let first = !page.dirty
        page.dirty=true
        if page===p {if first || (page.url==nil && page.shortName != lastTabName) {buttons()};refresh()}
        schedule()
    }
    func textViewDidChangeSelection(_ n:Notification){if let v=n.object as? Editor,v===p?.e {refresh()}}
    @objc func scrolled(){if let page=p {decorate();sync(page.sc,preview)}}
    var busy=false
    func decorate(){
        gutter.needsDisplay=true
        guard !busy else{return}
        busy=true;defer{busy=false}
        p.decor.refresh(language:e.language,matches:e.matches)
    }
    func refresh(){
        guard p != nil else{return}
        let r=e.selectedRange(),i=e.row(r.location)
        if r.length>0 && r.length<=256 && e.editRanges.count==1 {e.refreshMatches()} else {e.matches=[]}
        let t=p.tools
        let end=t.newline=="\n" ? "LF":t.newline=="\r" ? "CR":"CRLF"
        let indent=t.indent=="\t" ? "Tabs":"Spaces \(t.indent.count)"
        let count=e.editRanges.count
        let selection=count>1 ? "\(count) cursors":"\(r.length) selected   \(e.matches.count) matches"
        status.stringValue="Ln \(i+1), Col \(r.location-e.starts[i]+1)     \(selection)     \(indent)     \(t.encodingLabel)     \(end)     \(e.language.isEmpty ? "Plain Text":e.language.uppercased())"
        status.stringValue+="     "+p.counts
        decorate()
    }
    @objc func recentFile(_ item:NSMenuItem){if let path=item.representedObject as? String {open(URL(fileURLWithPath:path))}}
    @objc func option(_ sender:NSMenuItem){
        switch sender.tag {
        case 1:prefs.set(!prefs.bool(forKey:"hideTree"),forKey:"hideTree");layout()
        case 2:prefs.set(wrap,forKey:"nowrap");configure()
        case 3,4,5:
            let size=sender.tag==5 ? 14:min(48,max(9,prefs.integer(forKey:"size")+(sender.tag==3 ? 1:-1)))
            prefs.set(size,forKey:"size")
            for page in pages {page.e.font = .monospacedSystemFont(ofSize:CGFloat(size),weight:.regular)}
        case 6,7:
            let i=pages.firstIndex{$0===p} ?? 0
            show(pages[(i+pages.count+(sender.tag==6 ? 1:-1))%pages.count]);checkDisk()
        case 8:
            let alert=NSAlert();alert.messageText="Editor Settings"
            let panel=NSStackView()
            panel.orientation = .vertical;panel.alignment = .leading
            let restore=NSButton(checkboxWithTitle:"Restore tabs and unsaved drafts on launch",target:nil,action:nil)
            restore.state=prefs.bool(forKey:"forget") ? .off:.on
            let box=NSPopUpButton();box.addItems(withTitles:["2 spaces","4 spaces","8 spaces","Tab"])
            box.selectItem(at:[2,4,8,0].firstIndex(of:prefs.integer(forKey:"spaces")) ?? 1)
            for v in [restore,NSTextField(labelWithString:"Default indentation"),box] as [NSView]{panel.addArrangedSubview(v)}
            panel.frame=NSRect(x:0,y:0,width:340,height:92)
            alert.accessoryView=panel;alert.addButton(withTitle:"Apply");alert.addButton(withTitle:"Cancel")
            if alert.runModal() == .alertFirstButtonReturn {
                prefs.set(restore.state == .off,forKey:"forget")
                let n=[2,4,8,0][box.indexOfSelectedItem];prefs.set(n,forKey:"spaces")
                e.indent=n==0 ? "\t":String(repeating:" ",count:n);p.tools.indent=e.indent
                snapshot()
            }
        default:break
        }
        refresh()
    }
    func menus(){
        let bar=NSMenu()
        func menu(_ title:String)->NSMenu{
            let m=NSMenu(title:title)
            bar.addItem(withTitle:title,action:nil,keyEquivalent:"").submenu=m
            return m
        }
        func add(_ m:NSMenu,_ title:String,_ key:String,_ sel:Selector,_ target:AnyObject?,_ tag:Int=0,_ mods:NSEvent.ModifierFlags = .command){
            let b=m.addItem(withTitle:title,action:sel,keyEquivalent:key)
            b.target=target;b.tag=tag;b.keyEquivalentModifierMask=mods
        }
        let app=menu("MyTextEditor")
        add(app,"Settings…",",",#selector(option(_:)),self,8)
        add(app,"Hide MyTextEditor","h",#selector(NSApplication.hide(_:)),NSApp)
        add(app,"Quit MyTextEditor","q",#selector(NSApplication.terminate(_:)),NSApp)
        let file=menu("File")
        add(file,"New Tab","n",#selector(newFile),self)
        add(file,"Open…","o",#selector(loadFile),self)
        add(file,"Open Folder…","o",#selector(openFolder),self,0,[.command,.shift])
        add(file,"Follow Current File’s Folder","",#selector(followFile),self)
        let rec=NSMenu(title:"Open Recent")
        file.addItem(withTitle:"Open Recent",action:nil,keyEquivalent:"").submenu=rec
        for path in recent {add(rec,path,"",#selector(recentFile(_:)),self);rec.items.last?.representedObject=path}
        add(file,"Save","s",#selector(save),self)
        add(file,"Save All","s",#selector(saveAll),self,0,[.command,.option])
        add(file,"Save As…","s",#selector(saveAs),self,0,[.command,.shift])
        add(file,"Close Tab","w",#selector(closeTab),self)
        add(file,"Close All","w",#selector(closeAll),self,0,[.command,.option])
        add(file,"Reopen Closed Tab","t",#selector(reopen),self,0,[.command,.shift])
        sidebar.installMenu(file)
        let edit=menu("Edit")
        for (name,key,action) in [("Undo","z","undo:"),("Redo","Z","redo:"),("Cut","x","cut:"),("Copy","c","copy:"),("Paste","v","paste:"),("Select All","a","selectAll:")] {
            add(edit,name,key.lowercased(),NSSelectorFromString(action),nil,0,key=="Z" ? [.command,.shift]:.command)
        }
        extras.addMenu(app,edit:edit,editor:e)
        add(edit,"Find in Folder…","f",#selector(findFolder),self,0,[.command,.shift])
        add(edit,"Compare Files…","",#selector(compareFiles),self)
        p.tools.addMenu(edit)
        bar.addItem(withTitle:"Tab",action:nil,keyEquivalent:"").submenu=tabMenu(p)
        let code=menu("Code")
        add(code,"Select All Occurrences","l",#selector(Editor.occurrences),e,0,[.command,.shift])
        add(code,"Toggle Line Comment","/",#selector(Editor.comment),e)
        let up="\u{f700}",down="\u{f701}"
        let cmds:[(String,String,NSEvent.ModifierFlags)]=[("Select Next Occurrence","d",.command),("Add Cursor Above",up,[.option,.command]),("Add Cursor Below",down,[.option,.command]),("Toggle Block Comment","a",[.option,.shift]),("Duplicate Lines",down,[.option,.shift]),("Delete Lines","k",[.command,.shift]),("Move Lines Up",up,.option),("Move Lines Down",down,.option)]
        for (i,c) in cmds.enumerated(){add(code,c.0,c.1,#selector(Editor.command(_:)),e,i+1,c.2)}
        let view=menu("View")
        for (i,c) in [("Toggle Folder Tree","b"),("Toggle Word Wrap","z"),("Zoom In","="),("Zoom Out","-"),("Actual Size","0"),("Next Tab","]"),("Previous Tab","[")].enumerated(){
            add(view,c.0,c.1,#selector(option(_:)),self,i+1,i==1 ? .option:i>=5 ? [.command,.shift]:.command)
        }
        p.decor.addMenu(view)
        NSApp.mainMenu=bar
    }
}
let app=NSApplication.shared
app.setActivationPolicy(.regular)
app.appearance=NSAppearance(named:.aqua)
let controller=Controller()
app.delegate=controller
app.run()

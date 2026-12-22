import AppKit

final class Divider:NSView {
    var change:((CGFloat)->Void)?
    override func resetCursorRects(){addCursorRect(bounds,cursor:.resizeLeftRight)}
    override func mouseDragged(with event:NSEvent){change?(event.locationInWindow.x)}
    override func draw(_ dirtyRect:NSRect){
        NSColor.separatorColor.setFill()
        NSRect(x:bounds.midX,y:0,width:1,height:bounds.height).fill()
    }
}

extension Controller {
    func setupWorkspace(){
        extras.onNote={[weak self] in self?.note()}
        sidebar.onMove={[weak self] old,new in self?.relocate(old,new)}
        sideHandle.change={[weak self] x in
            guard let self else{return}
            prefs.set(max(140,min(x,w.contentView!.bounds.width-380)),forKey:"sidebarWidth")
            layout()
        }
        splitHandle.change={[weak self] x in
            guard let self else{return}
            prefs.set(max(0.25,min(0.75,(x-host.frame.minX)/host.bounds.width)),forKey:"fraction")
            configure()
        }
        w.contentView?.addSubview(sideHandle)
        host.addSubview(splitHandle)
        preview.contentView.postsBoundsChangedNotifications=true
        NotificationCenter.default.addObserver(self,selector:#selector(previewMoved),name:NSView.boundsDidChangeNotification,object:preview.contentView)
        if !CommandLine.arguments.contains("--test"){
            let timer=Timer(timeInterval:2,target:self,selector:#selector(poll),userInfo:nil,repeats:true)
            RunLoop.main.add(timer,forMode:.default)
        }
    }
    func applicationDockMenu(_ sender:NSApplication)->NSMenu?{
        let menu=NSMenu()
        menu.addItem(withTitle:"New Text File",action:#selector(note),keyEquivalent:"").target=self
        return menu
    }
    @objc func note(){
        newFile()
        w.deminiaturize(nil)
        w.makeKeyAndOrderFront(nil)
        NSApp.activate()
        w.makeFirstResponder(e)
    }
    func relocate(_ old:URL,_ new:URL?){
        for page in pages {
            guard let file=page.url else {continue}
            let path=file.standardizedFileURL.path,root=old.standardizedFileURL.path
            guard path==root || path.hasPrefix(root+"/") else{continue}
            page.url=new.map{URL(fileURLWithPath:$0.path+String(path.dropFirst(root.count)))}
            page.e.language=page.url?.pathExtension.lowercased() ?? ""
            if new==nil {page.date=nil;page.dirty=true}
        }
        show(p)
        snapshot()
    }
    func tabMenu(_ page:Page)->NSMenu {
        let menu=NSMenu()
        let names=[page.pinned ? "Unpin Tab":"Pin Tab","Duplicate Tab","Close Other Tabs","Revert to Saved…","Reveal in Finder","Copy File Path","Copy Filename"]
        for (i,name) in names.enumerated() where i<3 || page.url != nil {
            let item=menu.addItem(withTitle:name,action:#selector(tabAction(_:)),keyEquivalent:"")
            item.target=self;item.tag=i;item.representedObject=page
        }
        return menu
    }
    @objc func tabAction(_ sender:NSMenuItem){
        guard let page=sender.representedObject as? Page,pages.contains(where:{$0===page}) else{return}
        if page !== p {show(page)}
        switch sender.tag {
        case 0:page.pinned.toggle();buttons();menus();schedule()
        case 1:
            var copy=page.draft()
            copy.url=nil;copy.text=page.e.string;copy.stamp=nil;copy.pinned=false
            restore(copy)
        case 2:closeAllTabs(keeping:page){self.canClose()}
        case 3:
            if let u=page.url, !page.dirty || ask("Discard your changes to \(page.name)?",["Cancel","Revert"])==1 {open(u,reload:true)}
        case 4:if let u=page.url {NSWorkspace.shared.activateFileViewerSelecting([u])}
        default:
            guard let u=page.url else{return}
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(sender.tag==5 ? u.path:u.lastPathComponent,forType:.string)
        }
    }
    @objc func findFolder(){
        search.find(in:sidebar.folderURL){[weak self] url,line in
            guard let self else{return}
            open(url)
            guard p.url?.path==url.path else{return}
            let pos=e.starts[max(0,min(line-1,e.starts.count-1))]
            let range=NSRange(location:pos,length:0)
            e.setSelectedRange(range);e.scrollRangeToVisible(range)
        }
    }
    @objc func compareFiles(){search.compare()}
    @objc func poll(){if NSApp.isActive && NSApp.modalWindow==nil {checkDisk()}}
    func checkDisk(){
        guard !checking,let page=p,let url=page.url else{return}
        checking=true
        let previous=page.date
        Task {
            defer{checking=false}
            let latest=await Task.detached(priority:.utility){stamp(url)}.value
            guard let latest,page===p,page.url==url,page.date==previous,latest != previous,
                  latest != page.dismissed,NSApp.modalWindow==nil else{return}
            if page.dirty && ask("The disk copy of \(page.name) changed.",["Keep Editor Copy","Reload from Disk"]) != 1 {
                page.dismissed=latest
            } else {open(url,reload:true)}
        }
    }
    func remember(_ page:Page){
        guard let path=page.url?.path else{return}
        var positions=prefs.dictionary(forKey:"locations") as? [String:[Double]] ?? [:]
        if positions.count>=100,let first=positions.keys.first {positions.removeValue(forKey:first)}
        positions[path]=[Double(page.e.selectedRange().location),page.sc.contentView.bounds.minY,page.previewing ? 1:0]
        prefs.set(positions,forKey:"locations")
    }
    func position(_ page:Page,_ draft:Draft){
        let pos=min(draft.pos,page.e.textStorage!.length)
        page.e.setSelectedRange(NSRange(location:pos,length:0))
        page.pinned=draft.pinned ?? false
        page.previewing=draft.preview ?? false
        configure()
        renderPreview()
        page.e.scrollRangeToVisible(page.e.selectedRange())
        if let y=draft.y {page.sc.contentView.scroll(to:NSPoint(x:0,y:y))}
        buttons();menus()
    }
    func sync(_ source:NSScrollView,_ destination:NSScrollView){
        guard !syncing,let page=p,page.previewing,source.documentView != nil else{return}
        let extent=source.documentView!.bounds.height-source.contentSize.height
        let other=(destination.documentView?.bounds.height ?? 0)-destination.contentSize.height
        guard extent>0,other>0 else{return}
        let y=max(0,min(other,source.contentView.bounds.minY/extent*other))
        if abs(y-destination.contentView.bounds.minY)<1{return}
        syncing=true
        destination.contentView.scroll(to:NSPoint(x:0,y:y))
        destination.reflectScrolledClipView(destination.contentView)
        syncing=false
    }
    @objc func previewMoved(){if let page=p {sync(preview,page.sc)}}
    @objc func countText(){
        guard let page=p else{return}
        let text=page.e.string
        let revision=page.revision
        Task {
            let result=await Task.detached(priority:.utility){
                var words=0,inside=false
                for c in text.utf8 {
                    let space=c==32 || (9...13).contains(c)
                    if !space && !inside {words+=1}
                    inside = !space
                }
                return "\(words) words   \(text.count) chars"
            }.value
            guard page.revision==revision else{return}
            page.counts=result
            if page===p {refresh()}
        }
    }
}

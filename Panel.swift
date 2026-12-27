import Cocoa
typealias Row = [String:Any]
let root = Bundle.main.resourceURL!
let runtime = FileManager.default.temporaryDirectory.appendingPathComponent("local.contextpilot.panel-v3")
let support = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("ContextPilot")
try! FileManager.default.createDirectory(at:runtime,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
enum InterfaceLanguage:String {
    case english="en", chinese="zh-Hans"
    func callAsFunction(_ en:String,_ zh:String)->String {self == .chinese ? zh:en}

    // Rule sources come from the helper. Translate only their visible names.
    func scopeName(_ source:String)->String {
        switch source {
        case "全局":return self("Global",source)
        case "项目":return self("Project",source)
        case "工作区":return self("Workspace",source)
        case "单条":return self("Chat",source)
        default:return source
        }
    }
}
struct Entry:Equatable {
    var id:String, title:String, note:String
    var hot=false
    var group=false,open=false,level=0,mark=0,locked=false
    var detail="",badge="",source="",scope=""
}
class Rail:NSScroller {
    override class var isCompatibleWithOverlayScrollers:Bool {false}
    override func draw(_ rect:NSRect) {
        NSColor.controlBackgroundColor.setFill();bounds.fill()
        if let list=enclosingScrollView as? List,CGFloat(list.rows.count*list.step)+list.extra<=list.contentSize.height{return}
        NSColor.secondaryLabelColor.setFill()
        let track=self.rect(for:.knob).insetBy(dx:4,dy:1)
        NSBezierPath(roundedRect:track,xRadius:4,yRadius:4).fill()
    }
}
class List:NSScrollView,NSTableViewDataSource,NSTableViewDelegate {
    let table=NSTableView()
    var ui=InterfaceLanguage.english
    private var renderedLanguage=InterfaceLanguage.english
    func selectionLabel(_ r:Entry)->String {
        (r.group ? ui("Entire project, including future chats, ","整个项目，含以后新增，"):"")+r.title
    }
    var step:Int {summary ? 32:44}
    var summary=false
    var editors=[String:InlineEditor]()
    var heights=[String:CGFloat]()
    var extra:CGFloat=0
    func tableView(_ tableView:NSTableView,heightOfRow row:Int)->CGFloat {
        CGFloat(step)+(summary && rows.indices.contains(row) ? heights[rows[row].id] ?? 0:0)
    }
    func updateSummary(_ next:[Entry],panels:[String:InlineEditor],height:CGFloat,offset:CGFloat){
        let sizes=panels.mapValues{$0.frame.height}
        let delta=sizes.values.reduce(0,+)
        let needed=CGFloat(next.count*32)+delta>height-2
        let relabel=renderedLanguage != ui
        let changed=relabel || rows != next || heights != sizes || hasVerticalScroller != needed
        renderedLanguage=ui
        if hasVerticalScroller != needed {hasVerticalScroller=needed;tile()}
        let focused=changed ? window?.firstResponder as? NSView:nil
        var focusRow:(String,Int)?
        if let button=focused as? Button,let cell=button.superview as? FlippedCell,!(cell is InlineEditor),
           let index=cell.subviews.firstIndex(of:button) {
            let row=table.row(for:cell)
            if rows.indices.contains(row){focusRow=(rows[row].id,index)}
        }
        let field=changed ? (window?.firstResponder as? NSTextView):nil
        let input=field?.delegate as? NSTextField
        let selection=field?.selectedRange()
        editors=panels
        heights=sizes;extra=delta;rows=next
        table.tableColumns.first?.width=contentSize.width
        if changed {
            NSAnimationContext.runAnimationGroup { context in
                context.duration=0
                table.reloadData()
                table.layoutSubtreeIfNeeded()
            }
            window?.recalculateKeyViewLoop()
            if let (id,slot)=focusRow,let i=rows.firstIndex(where:{$0.id==id}),
               let cell=table.view(atColumn:0,row:i,makeIfNecessary:false),
               cell.subviews.indices.contains(slot),let b=cell.subviews[slot] as? Button,b.canBecomeKeyView {
                window?.makeFirstResponder(b)
            }
            if let focused=focused, focused.isDescendant(of:table),focused.canBecomeKeyView,window?.firstResponder !== focused {
                window?.makeFirstResponder(focused)
            }
        }
        // AppKit can defer rebuilding a visible row after a language change.
        if relabel,let input=input,input.window==nil,let editor=input.superview as? InlineEditor,
           let row=rows.firstIndex(where:{panels[$0.id]===editor}),table.visibleRect.intersects(table.rect(ofRow:row)) {
            _=table.rowView(atRow:row,makeIfNecessary:true)
        }
        if let input=input,input.window != nil,!input.isHiddenOrHasHiddenAncestor,input.currentEditor()==nil {
            window?.makeFirstResponder(input)
            if let selection=selection {(input.currentEditor() as? NSTextView)?.setSelectedRange(selection)}
        }
        let top=max(0,min(table.frame.height-contentSize.height,offset))
        if contentView.bounds.minY != top {contentView.scroll(to:NSPoint(x:0,y:top));reflectScrolledClipView(contentView)}
    }
    var rows=[Entry]()
    var editScope:(String)->Void={_ in}
    var action:(String,Bool)->Void={_,_ in}
    override init(frame:NSRect){
        super.init(frame:frame)
        verticalScroller=Rail();hasVerticalScroller=true;scrollerStyle = .legacy;autohidesScrollers=false
        borderType = .bezelBorder
        table.headerView=nil;table.rowHeight=44;table.intercellSpacing = .zero
        let col=NSTableColumn(identifier:NSUserInterfaceItemIdentifier("item"))
        col.width=320;table.addTableColumn(col)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.dataSource=self;table.delegate=self
        table.backgroundColor = .controlBackgroundColor
        table.selectionHighlightStyle = .none
        documentView=table
    }
    required init?(coder:NSCoder){fatalError()}
    func update(_ next:[Entry]){
        table.tableColumns.first?.width=contentSize.width
        let relabel=renderedLanguage != ui
        renderedLanguage=ui
        guard relabel || next != rows else{return}
        // Keep the actual focused controls alive when only the selection changed.
        if !relabel && !summary && next.count==rows.count && zip(next,rows).allSatisfy({a,b in
            a.id==b.id && a.open==b.open && a.level==b.level &&
            a.locked==b.locked && (a.mark<0)==(b.mark<0) && a.note.isEmpty==b.note.isEmpty
        }) {
            let before=rows
            rows=next
            for i in next.indices where next[i] != before[i] {
                guard let cell=table.view(atColumn:0,row:i,makeIfNecessary:false),
                      let b=cell.subviews.first as? Button else{continue}
                let r=next[i]
                if before[i].title != r.title {
                    (b.subviews[0] as? NSTextField)?.stringValue=(r.group ? (r.open ? "⌄  ":"›  "):"")+r.title.components(separatedBy:.newlines).joined(separator:" ")
                    b.toolTip=r.title
                }
                (b.subviews[1] as? NSTextField)?.stringValue=r.note
                b.setAccessibilityLabel(r.title+" "+r.note)
                if r.mark>=0,let box=cell.subviews[1] as? Button {
                    box.image=NSImage(systemSymbolName:["square","checkmark.square.fill","minus.square"][r.mark],accessibilityDescription:nil)
                    box.setAccessibilityValue(r.mark)
                    box.setAccessibilityLabel(selectionLabel(r))
                    if !r.group {box.toolTip=r.title}
                    cell.wantsLayer=true
                    cell.layer?.backgroundColor=NSColor(calibratedWhite:0.5,alpha:r.mark==1 ? 0.12:0).cgColor
                }
            }
            return
        }
        let y=contentView.bounds.minY,i=max(0,Int(y/CGFloat(step)))
        var oldIndex=i
        if !summary,let window=window {
            let point=table.convert(window.mouseLocationOutsideOfEventStream,from:nil)
            let hover=table.row(at:point)
            if hover>=0 && table.visibleRect.contains(point) {oldIndex=hover}
        }
        let anchor=oldIndex<rows.count ? rows[oldIndex].id:""
        rows=next;table.reloadData();table.layoutSubtreeIfNeeded()
        let pos=i==0 ? 0:i+(next.firstIndex{$0.id==anchor} ?? oldIndex)-oldIndex
        contentView.scroll(to:NSPoint(x:0,y:max(0,min(table.frame.height-contentSize.height,CGFloat(pos*step)+y.truncatingRemainder(dividingBy:CGFloat(step))))))
        reflectScrolledClipView(contentView)
    }
    func tableView(_ tableView:NSTableView,rowViewForRow row:Int)->NSTableRowView? {
        summary && rows[row].hot ? WarningRow():nil
    }
    func numberOfRows(in tableView:NSTableView)->Int{rows.count}
    func tableView(_ t:NSTableView,viewFor c:NSTableColumn?,row i:Int)->NSView? {
        let r=rows[i],w=contentSize.width
        let cell=FlippedCell(frame:NSRect(x:0,y:0,width:w,height:CGFloat(step)))
        let b=Button(frame:NSRect(x:0,y:0,width:r.group ? w-44:w,height:CGFloat(step)))
        b.isBordered=false;b.title="";b.toolTip=r.title;b.target=b;b.action=#selector(Button.fire)
        b.run={[weak self] in self?.action(r.id,false)}
        b.setAccessibilityLabel(r.title+" "+r.note)
        if r.locked && r.mark<0 {b.setAccessibilityRole(.staticText);b.target=nil;b.action=nil;b.refusesFirstResponder=true}
        cell.addSubview(b)
        let x=CGFloat(r.level*14+9)
        let l=NSTextField(labelWithString:(r.group ? (r.open ? "⌄  ":"›  "):"")+r.title.components(separatedBy:.newlines).joined(separator:" "))
        l.frame=NSRect(x:x,y:r.note.isEmpty ? 12:4,width:w-x-46,height:20)
        l.font = .systemFont(ofSize:14,weight:r.group ? .semibold:.regular)
        if r.id=="other" {
            l.textColor=NSColor(name:nil){a in
                a.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
                    ? NSColor(srgbRed:0.65,green:0.76,blue:0.88,alpha:1)
                    : NSColor(srgbRed:0.26,green:0.37,blue:0.50,alpha:1)
            }
        }
        l.lineBreakMode = .byTruncatingTail;l.maximumNumberOfLines=1;b.addSubview(l)
        let sub=NSTextField(labelWithString:r.note)
        sub.frame=NSRect(x:x,y:24,width:w-x-44,height:17)
        sub.font = .systemFont(ofSize:12);sub.textColor = .secondaryLabelColor
        sub.lineBreakMode = .byTruncatingTail;b.addSubview(sub)
        if summary {
            let tag=NSTextField(labelWithString:r.badge)
            tag.font = .systemFont(ofSize:11,weight:.medium)
            tag.alignment = .center;tag.textColor = .labelColor
            tag.sizeToFit()
            let tw=min(134,tag.frame.width+10)
            let tint:NSColor=r.source=="全局" ? .systemBlue:r.source=="单条" ? .systemYellow:NSColor(srgbRed:0.53,green:0.39,blue:0.85,alpha:1)
            sub.isHidden=r.group
            if r.group {
                if r.id.hasPrefix("option:"){l.stringValue=r.title}
                let reserve=r.scope.isEmpty ? 0:tw+12
                b.frame.size.width=w-reserve
                l.frame=NSRect(x:x,y:6,width:w-x-reserve-4,height:20)
                if !r.scope.isEmpty {
                    let link=Button(frame:NSRect(x:w-reserve,y:4,width:tw+6,height:24))
                    link.title=r.badge;link.isBordered=false;link.font=tag.font
                    link.wantsLayer=true;link.layer?.cornerRadius=6
                    link.layer?.backgroundColor=tint.withAlphaComponent(0.16).cgColor
                    link.target=link;link.action=#selector(Button.fire)
                    link.run={[weak self] in self?.editScope(r.scope)}
                    link.setAccessibilityLabel(r.title+" "+r.badge)
                    cell.addSubview(link)
                }
            } else {
                b.toolTip=r.title+"\n"+r.detail
                b.setAccessibilityHelp(b.toolTip)
                b.frame.size.width=w-34
                let right=w-36-tw
                let usage=ceil((r.note as NSString).size(withAttributes:[.font:NSFont.monospacedDigitSystemFont(ofSize:12,weight:.medium)]).width)+15
                l.frame=NSRect(x:x,y:6,width:max(20,right-usage-x-3),height:20)
                sub.frame=NSRect(x:right-usage,y:7,width:usage-3,height:18)
                sub.alignment = .right
                sub.font = .monospacedDigitSystemFont(ofSize:12,weight:.medium)
                sub.textColor=r.note.contains("%") ? .labelColor:.secondaryLabelColor
                tag.frame=NSRect(x:right,y:7,width:tw,height:18)
                tag.wantsLayer=true;tag.layer?.cornerRadius=5
                let base=NSColor.controlBackgroundColor.usingColorSpace(.sRGB)
                tag.layer?.backgroundColor=(base?.blended(withFraction:0.19,of:tint) ?? tint.withAlphaComponent(0.19)).cgColor
                b.addSubview(tag)
                let warning=r.hot ? ui("Threshold reached, ","达到提醒比例，"):""
                b.setAccessibilityLabel(warning+r.title+" "+r.note+" "+r.badge+ui(", edit chat alert","，设置此对话提醒"))
            }
        }
        if r.mark == -2 {
            l.frame.size.width=w-x-98
            b.toolTip=r.title+"\n"+ui("No readable local usage records. Monitoring is unavailable.","没有可读取的本地用量记录，无法监测。")
            b.setAccessibilityLabel(r.title+", "+ui("No local usage","无本地用量"))
            b.setAccessibilityHelp(b.toolTip)
            let unavailable=NSTextField(labelWithString:ui("No local data","无本地用量"))
            unavailable.frame=NSRect(x:w-88,y:13,width:84,height:18)
            unavailable.font = .systemFont(ofSize:12)
            unavailable.textColor = .secondaryLabelColor
            b.addSubview(unavailable)
        }
        if r.mark >= 0 {
            let box=Button(frame:NSRect(x:w-41,y:2,width:40,height:40))
            box.title="";box.isBordered=false
            box.image=NSImage(systemSymbolName:["square","checkmark.square.fill","minus.square"][r.mark],accessibilityDescription:nil)
            box.contentTintColor = .labelColor
            box.target=box;box.action=#selector(Button.fire)
            if summary {box.frame=NSRect(x:w-33,y:4,width:24,height:24);box.enter=b.run;box.toolTip=ui("Stop monitoring this chat","停止监测此对话")}
            box.run={[weak self] in self?.action(r.id,true)}
            box.setAccessibilityRole(.checkBox);box.setAccessibilityValue(r.mark)
            box.setAccessibilityLabel(selectionLabel(r))
            if !summary {box.toolTip=r.group ? ui("Monitor the entire project, including future chats","勾选整个项目，含以后新增"):r.title}
            else {box.setAccessibilityLabel(ui("Stop monitoring ","停止监测 ")+r.title)}
            box.isEnabled = !r.locked
            cell.addSubview(box)
        }
        if !summary && r.mark==1 {cell.wantsLayer=true;cell.layer?.backgroundColor=NSColor(calibratedWhite:0.5,alpha:0.12).cgColor}
        let line=NSBox(frame:NSRect(x:8,y:0,width:w-16,height:1));line.boxType = .separator;cell.addSubview(line)
        if summary,let editor=editors[r.id] {
            editor.frame.origin=NSPoint(x:-min(5,t.frameOfCell(atColumn:0,row:i).minX),y:32)
            cell.addSubview(editor)
        }
        return cell
    }
}
class FlippedCell:NSView {override var isFlipped:Bool {true}}
class InlineEditor:FlippedCell {
    var key="",custom=false,enabled=true
    override func draw(_ rect:NSRect){
        NSColor.controlBackgroundColor.setFill();bounds.fill()
        NSColor.secondaryLabelColor.withAlphaComponent(0.08).setFill()
        NSBezierPath(roundedRect:bounds.insetBy(dx:5,dy:1),xRadius:6,yRadius:6).fill()
    }
}
class Canvas:NSView {
    override func draw(_ dirtyRect:NSRect){NSColor.windowBackgroundColor.setFill();bounds.fill()}
    override var isFlipped:Bool {true}
    override var mouseDownCanMoveWindow:Bool {true}
}
class Panel:NSPanel {override var canBecomeKey:Bool {true}}
class Choice:NSSegmentedControl {
    override func keyDown(with event:NSEvent) {
        guard [123,124,36,76,49].contains(event.keyCode) else {super.keyDown(with:event);return}
        guard !event.isARepeat,isEnabled else{return}
        let next=selectedSegment+(event.keyCode==123 ? -1:event.keyCode==124 ? 1:0)
        guard next>=0,next<segmentCount,isEnabled(forSegment:next) else{return}
        selectedSegment=next
        sendAction(action,to:target)
    }
    override var canBecomeKeyView:Bool {isEnabled && !isHiddenOrHasHiddenAncestor}
}
class Button:NSButton {
    override var canBecomeKeyView:Bool {isEnabled && !refusesFirstResponder && !isHiddenOrHasHiddenAncestor}
    override func hitTest(_ point:NSPoint)->NSView? {super.hitTest(point)==nil ? nil:self}
    var enter:(()->Void)?
    var run:()->Void = {}
    @objc func fire(){run()}
    override func keyDown(with event:NSEvent){
        if [36,76].contains(event.keyCode),let enter=enter {if !event.isARepeat {enter()};return}
        if [36,76,49].contains(event.keyCode) {
            if !event.isARepeat {performClick(nil)}
        } else {super.keyDown(with:event)}
    }
}
class Bridge {
    var child:Process?
    var input=Pipe(),output=Pipe()
    let queue=DispatchQueue(label:"local.panel")
    func ask(_ x:Row, _ done:@escaping(Row)->Void){
        queue.async {
            var result:Row=["failed":true]
            defer {let response=result;DispatchQueue.main.async {done(response)}}
            do {
                if self.child?.isRunning != true {
                    let p=Process()
                    self.input=Pipe();self.output=Pipe()
                    // Match the sandbox root to the home the Python helper actually uses.
                    let userHome=FileManager.default.homeDirectoryForCurrentUser
                    let home=userHome.appendingPathComponent(".codex").path
                    p.environment=["HOME":userHome.path,"PATH":"/usr/bin:/bin:/usr/sbin:/sbin","TMPDIR":runtime.path]
                    p.executableURL=URL(fileURLWithPath:"/usr/bin/sandbox-exec")
                    p.arguments=["-D","CP_ROOT="+home,"-p","(version 1)(allow default)(deny file-write* (subpath (param \"CP_ROOT\")))(deny network*)",
                                 "/usr/bin/python3","-B","-E","-s",root.appendingPathComponent("assistant.py").path,
                                 runtime.appendingPathComponent("run").path,support.path]
                    p.currentDirectoryURL=runtime
                    p.standardInput=self.input;p.standardOutput=self.output
                    p.standardError=FileHandle.nullDevice
                    try p.run();self.child=p
                }
                var data=try JSONSerialization.data(withJSONObject:x)
                data.append(10)
                try self.input.fileHandleForWriting.write(contentsOf:data)
                var response=Data()
                repeat {
                    let chunk=self.output.fileHandleForReading.availableData
                    if chunk.isEmpty {return}
                    response.append(chunk)
                } while response.last != 10
                if let value=try JSONSerialization.jsonObject(with:response) as? Row {result=value}
            }catch{}
        }
    }
}
private let warningColor=NSColor(name:nil){a in
    a.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
        ? NSColor(srgbRed:0.39,green:0.30,blue:0.06,alpha:1)
        : NSColor(srgbRed:1,green:0.92,blue:0.56,alpha:1)
}
final class WarningRow:NSTableRowView {
    override func drawBackground(in dirtyRect:NSRect) {
        super.drawBackground(in:dirtyRect)
        warningColor.setFill()
        NSRect(x:0,y:isFlipped ? 0:bounds.height-32,width:bounds.width,height:32).fill()
    }
}
final class AlertPanel:NSPanel {
    override var canBecomeKey:Bool {false}
    override var canBecomeMain:Bool {false}
    let heading=NSTextField(labelWithString:"")
    let conversation=NSTextField(labelWithString:"")
    let details=NSTextField(labelWithString:"")
    let show=Button(),dismiss=Button()
    init(){
        super.init(contentRect:NSRect(x:0,y:0,width:324,height:145),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        animationBehavior = .none;level = .statusBar;collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        isReleasedWhenClosed=false;hidesOnDeactivate=false;hasShadow=true;isOpaque=false;backgroundColor = .clear
        let card=FlippedCell(frame:NSRect(origin:.zero,size:frame.size))
        card.wantsLayer=true;card.layer?.cornerRadius=15;card.layer?.masksToBounds=true
        contentView=card
        for (i,label) in [heading,conversation,details].enumerated(){
            label.frame=NSRect(x:18,y:[14,46,70][i],width:288,height:i==0 ? 27:21)
            label.font = .systemFont(ofSize:[18,14,13][i],weight:i==0 ? .bold:.medium)
            label.maximumNumberOfLines=1;label.lineBreakMode = .byTruncatingTail
            card.addSubview(label)
        }
        for (i,b) in [dismiss,show].enumerated(){
            b.frame=NSRect(x:CGFloat(16+i*149),y:101,width:141,height:31)
            b.font = .systemFont(ofSize:14,weight:.semibold)
            b.isBordered=false;b.wantsLayer=true;b.layer?.cornerRadius=8
            b.target=b;b.action=#selector(Button.fire);card.addSubview(b)
        }
        refreshColors()
    }
    func refreshColors(){
        effectiveAppearance.performAsCurrentDrawingAppearance {
            contentView?.layer?.backgroundColor=warningColor.cgColor
            dismiss.layer?.backgroundColor=NSColor.labelColor.withAlphaComponent(0.09).cgColor
            show.layer?.backgroundColor=NSColor.labelColor.cgColor
            show.contentTintColor = NSColor.windowBackgroundColor
            dismiss.contentTintColor = .labelColor
        }
    }
    func place(near main:NSWindow){
        let screen=(main.isVisible ? main.screen:NSScreen.screens.first{$0.frame.contains(NSEvent.mouseLocation)}) ?? NSScreen.main!
        let area=screen.visibleFrame.insetBy(dx:14,dy:14)
        let w=frame.width,h=frame.height
        let obstacle=main.frame.insetBy(dx:-12,dy:-12)
        let choices=[(area.maxX-w,area.maxY-h),(obstacle.minX-w,area.maxY-h),
                     (area.maxX-w,obstacle.minY-h),(area.minX,area.maxY-h),(area.minX,area.minY),(area.maxX-w,area.minY)]
        let points=choices.map{NSRect(x:$0.0,y:$0.1,width:w,height:h)}
        let safe=points.filter{area.contains($0) && (!main.isVisible || !obstacle.intersects($0))}
        let chosen=safe.first ?? points[0]
        if frame.origin != chosen.origin {setFrameOrigin(chosen.origin)}
    }
}

class App:NSObject,NSApplicationDelegate {
    var ui=InterfaceLanguage.english
    let banner=AlertPanel()
    var queue=[String](),incoming=[String:Double](),lastUsage=[String:Double]()
    var located=""
    var yellow=Set<String>()
    func receive(_ items:[Row]){
        for item in items where item["alert"] as? Bool==true {
            if let id=item["id"] as? String,let ratio=item["alertPercent"] as? Double {incoming[id]=ratio}
        }
    }
    func reconcile(){
        let active=Set(targets.compactMap{$0["id"] as? String})
        lastUsage=lastUsage.filter{active.contains($0.key)}
        yellow.removeAll()
        for t in targets {
            let id=t["id"] as! String
            if let n=t["used"] as? Double,let w=t["window"] as? Double,w>0 {lastUsage[id]=n*100/w}
            else if let percent=incoming[id] {lastUsage[id]=percent}
            let threshold=t["threshold"] as? Double ?? limit
            guard enabled,t["effective"] as? Bool==true,let percent=lastUsage[id],percent>=threshold else{continue}
            yellow.insert(id)
            if let ended=incoming[id],ended>=threshold,!queue.contains(id){queue.append(id)}
        }
        if !yellow.contains(located){located=""}
        queue.removeAll{!yellow.contains($0)}
        incoming.removeAll()
        presentNotice()
    }
    func presentNotice(){
        guard let id=queue.first,let t=targets.first(where:{$0["id"] as? String==id}),
              let percent=lastUsage[id] else {if banner.isVisible{banner.orderOut(nil)};return}
        let name=(t["name"] as? String ?? ui("Monitored chat","已监测对话")).components(separatedBy:.newlines).joined(separator:" ")
        let short=String(name.prefix(22))+(name.count>22 ? "…":"")
        let heading=t["used"] as? Double==nil ? ui("Last context usage ","上次上下文用量 "):ui("Context at ","上下文用量已达 ")
        banner.heading.stringValue=heading+fmt(percent)+"%"
        banner.conversation.stringValue=short
        let more=queue.count>1 ? ui("    ·    \(queue.count-1) more","    ·    另有 \(queue.count-1) 条提醒"):""
        banner.details.stringValue=ui("Threshold ","提醒阈值 ")+fmt(t["threshold"] as? Double ?? limit)+"%"+more
        banner.dismiss.title=ui("Dismiss","关闭")
        banner.show.title=ui("View","查看")
        banner.show.run={[weak self] in self?.acknowledge(id,view:true)}
        banner.dismiss.run={[weak self] in self?.acknowledge(id,view:false)}
        banner.refreshColors();banner.place(near:win)
        if !banner.isVisible {banner.orderFrontRegardless()}
    }
    func acknowledge(_ id:String,view:Bool){
        guard queue.first==id else{return}
        queue.removeFirst()
        if view {
            located=id
            expanded.insert("desktop");folded.removeAll()
            if !win.isVisible {win.orderFrontRegardless()}
            render()
            if let v=nodes["watch"] as? List,let i=v.rows.firstIndex(where:{$0.id==id}) {
                v.table.scrollRowToVisible(i)
                let row=v.table.convert(v.table.rect(ofRow:i),to:body)
                body.scrollToVisible(NSRect(x:row.minX,y:row.minY,width:row.width,height:32))
            }
        }
        presentNotice()
    }
    let api=Bridge()
    let win=Panel(contentRect:NSRect(x:0,y:0,width:380,height:295),styleMask:[.titled,.fullSizeContentView,.nonactivatingPanel],backing:.buffered,defer:false)
    let bar=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
    let view=Canvas()
    func applicationDidFinishLaunching(_ n:Notification){
        signal(SIGPIPE,SIG_IGN)
        win.titleVisibility = .hidden;win.titlebarAppearsTransparent=true
        win.isMovableByWindowBackground=true;win.hidesOnDeactivate=false
        win.level = .floating;win.isReleasedWhenClosed=false
        win.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary]
        win.contentView=view
        NotificationCenter.default.addObserver(forName:NSWindow.didEndLiveResizeNotification,object:win,queue:.main){[weak self] _ in self?.render()}
        NotificationCenter.default.addObserver(forName:NSWindow.didMoveNotification,object:win,queue:.main){[weak self] _ in
            guard let app=self,let area=app.win.screen?.visibleFrame else{return}
            if app.banner.isVisible {app.banner.place(near:app.win)}
            guard !area.contains(app.win.frame) else{return}
            DispatchQueue.main.async {app.render()}
        }
        let f=NSScreen.main!.visibleFrame
        win.setFrameTopLeftPoint(NSPoint(x:f.maxX-398,y:f.maxY-18))
        if let i=CommandLine.arguments.firstIndex(of:"--anchor"),CommandLine.arguments.count>i+2,
           let x=Double(CommandLine.arguments[i+1]),let y=Double(CommandLine.arguments[i+2]) {
            win.setFrameTopLeftPoint(NSPoint(x:x,y:NSScreen.screens[0].frame.maxY-y))
        }
        bar.button?.image=NSImage(systemSymbolName:"gauge.with.dots.needle.67percent",accessibilityDescription:"ContextPilot")
        bar.button?.toolTip="ContextPilot"
        bar.button?.target=self;bar.button?.action=#selector(toggle)
        bar.button?.sendAction(on:[.leftMouseUp,.rightMouseUp])
        render()
        win.orderFrontRegardless()
        tick()
        Timer.scheduledTimer(withTimeInterval:3,repeats:true){[self] _ in tick()}
    }
    var quitting=false
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        if writes==0 {return .terminateNow}
        quitting=true;return .terminateLater
    }
    func applicationWillTerminate(_ n:Notification){try? api.input.fileHandleForWriting.close()}
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool{showResults();return true}
    @objc func toggle(){
        if NSApp.currentEvent?.type == .rightMouseUp {
            let m=NSMenu()
            m.addItem(withTitle:ui("Quit ContextPilot","退出 ContextPilot"),action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
            bar.menu=m;bar.button?.performClick(nil);bar.menu=nil
        } else if win.isVisible {hide()} else {showResults()}
    }
    func showResults(){
        endPicking();editor="";custom=false;folded=[];chooser="";expanded.insert("desktop")
        scroll.contentView.scroll(to:.zero)
        (nodes["watch"] as? List)?.contentView.scroll(to:.zero)
        render();win.orderFrontRegardless();if banner.isVisible {banner.place(near:win)}
    }
    func hide(){if pending.isEmpty && expanded.contains("picker"){endPicking();render()};win.orderOut(nil)}
    func fmt(_ n:Double)->String{String(format:"%g",(n*100).rounded()/100)}
    let scroll=NSScrollView(), body=Canvas()
    var nodes=[String:NSView](),used=Set<String>(),expanded=Set<String>()
    var targets=[Row](),candidates=[Row]()
    var writes=0,revision=0
    var lastRemoval = -100.0
    var error="",pending=""
    var enabled=true,limit=85.0,ready=false,polling=false,custom=false
    var y:CGFloat=0
    var panels=[String:InlineEditor]()
    var lastAnchor=""
    var inline:InlineEditor {panels[singleID] ?? emptyPanel}
    let emptyPanel:InlineEditor={let p=InlineEditor();p.isHidden=true;return p}()
    func activate(_ sender:NSView) {
        guard let p=sender.superview as? InlineEditor else{return}
        editor=p.key;editEnabled=p.enabled;custom=p.custom
    }
    func controlKey(_ key:String)->String {singleID.isEmpty ? key:editor+"."+key}
    func discard(_ id:String){
        guard let p=panels.removeValue(forKey:id) else{return}
        p.removeFromSuperview()
        for k in Array(nodes.keys) where k.hasPrefix(p.key+"."){nodes.removeValue(forKey:k)}
    }
    var inRow=false
    var singleID:String {editor.hasPrefix("thread:local:") ? String(editor.dropFirst(13)):""}
    func node<T:NSView>(_ key:String,_ make:()->T,_ rect:NSRect,_ parent:NSView?=nil)->T{
        let slot=inRow ? controlKey(key):key
        let v=(nodes[slot] as? T) ?? make()
        let host=parent ?? (inRow ? inline:body)
        if v.superview !== host {host.addSubview(v);nodes[slot]=v}
        var frame=rect
        if inRow {
            frame.origin.x=rect.minX
            if rect.width>300 {frame.size.width=inline.frame.width-30}
            else if rect.minX>220 {frame.origin.x=inline.frame.width-10-rect.width}
            else {frame.size.width=inline.frame.width-(key=="custom" ? 156:82)}
        }
        used.insert(slot);v.isHidden=false;v.frame=frame
        return v
    }
    func label(_ key:String,_ text:String,_ size:CGFloat=14,_ strong:Bool=false,_ color:NSColor = .labelColor,_ frame:NSRect?=nil,_ parent:NSView?=nil){
        let width:CGFloat=338
        let l=node(key,{NSTextField(wrappingLabelWithString:"")},frame ?? NSRect(x:20,y:y,width:width,height:22),parent)
        l.font = .systemFont(ofSize:size,weight:strong ? .semibold:.regular)
        l.textColor=color;l.lineBreakMode = .byWordWrapping
        if l.stringValue != text {l.stringValue=text}
        if frame==nil {
            let h=ceil(l.cell!.cellSize(forBounds:NSRect(x:0,y:0,width:width,height:100000)).height)+3
            l.frame.size.height=h;y+=h+7
        }
    }
    func btn(_ key:String,_ text:String,_ main:Bool=false,_ rect:NSRect?=nil,_ top:Bool=false,_ action:@escaping()->Void){
        let b=node(key,{Button()},rect ?? NSRect(x:18,y:y,width:344,height:35),top ? view:nil)
        b.title=text;b.isBordered=false;b.wantsLayer=true;b.layer?.cornerRadius=9
        b.layer?.backgroundColor=(main ? NSColor(calibratedWhite:0.5,alpha:0.22) : top ? .clear : NSColor(calibratedWhite:0.5,alpha:0.13)).cgColor
        b.font = .systemFont(ofSize:top ? 13:14,weight:.medium)
        b.contentTintColor = .labelColor
        b.run={[weak self,weak b] in if let b=b {self?.activate(b)};action()};b.target=b;b.action=#selector(Button.fire)
        b.isEnabled=top || pending.isEmpty
        if rect==nil {y+=43}
    }
    func pair(_ key:String,_ a:String,_ b:String,_ first:@escaping()->Void,_ second:@escaping()->Void){
        btn(key,a,true,NSRect(x:18,y:y,width:213,height:34),false,first)
        btn(key+"Alt",b,false,NSRect(x:239,y:y,width:123,height:34),false,second)
        y+=42
    }
    func flip(_ key:String,_ text:String,_ value:Bool,_ change:@escaping(Bool)->Void){
        label(key+"Label",text,14,true,.labelColor,NSRect(x:20,y:y+5,width:268,height:23))
        let control=node(key,{Switch()},NSRect(x:318,y:y,width:44,height:27))
        control.state=value ? .on:.off;control.setAccessibilityLabel(text)
        control.run={[weak self,weak control] value in if let control=control {self?.activate(control)};change(value)};control.target=control;control.action=#selector(Switch.fire)
        control.isEnabled=ready && pending.isEmpty;y+=33
    }
    func field(_ key:String,_ hint:String,_ initial:String="",_ width:CGFloat=344){
        let f=node(key,{NSTextField(string:initial)},NSRect(x:18,y:y,width:width,height:30))
        f.placeholderString=hint;f.font = .systemFont(ofSize:14);f.bezelStyle = .roundedBezel
        f.isEditable=pending.isEmpty || pending=="language"
        f.setAccessibilityLabel(ui("Alert threshold in percent","提醒阈值百分比"))
        y+=37
    }
    func value(_ key:String)->String {(nodes[controlKey(key)] as? NSTextField)?.stringValue ?? ""}
    func disclosure(_ key:String,_ title:String,_ main:Bool=false,_ onOpen:(()->Void)?=nil){
        btn(key,(expanded.contains(key) ? "⌄  ":"›  ")+title,main){[self] in
            if expanded.remove(key)==nil {expanded.insert(key);onOpen?()}
            render()
        }
    }
    func amount(_ r:Row)->String{
        guard let w=r["window"] as? Double,w>0,let n=r["used"] as? Double else{return ui("Unknown","用量未知")}
        let value=fmt(n*100/w)+"%"
        return ui(value+" used","已用 "+value)
    }
    func switchLanguage(){
        let next:InterfaceLanguage=ui == .english ? .chinese:.english
        request(["op":"language","language":next.rawValue],"language"){[self] _ in
            ui=next
            presentNotice()
            tick()
        }
    }
    func render(){
        let old=scroll.contentView.bounds.origin
        if scroll.superview==nil {
            scroll.drawsBackground=false;scroll.hasVerticalScroller=true;scroll.autohidesScrollers=true
            scroll.scrollerStyle = .overlay;scroll.documentView=body;view.addSubview(scroll)
        }
        used=[];y=5
        if singleID.isEmpty {for id in Array(panels.keys) {discard(id)}}

        label("brand","ContextPilot",18,true,.labelColor,NSRect(x:19,y:15,width:135,height:26),view)
        btn("language",ui("中文","English"),false,NSRect(x:155,y:11,width:96,height:29),true,switchLanguage)
        let language=nodes["language"] as! Button
        language.isEnabled=ready && pending.isEmpty
        language.toolTip=ui("Switch to Simplified Chinese","切换为英文")
        language.setAccessibilityLabel(ui("中文, switch to Simplified Chinese","English，切换为英文"))
        btn("hide",ui("Hide","收起"),false,NSRect(x:251,y:11,width:56,height:29),true,hide)
        btn("quit",ui("Quit","退出"),false,NSRect(x:307,y:11,width:57,height:29),true){NSApp.terminate(nil)}
        let header:CGFloat=48
        picker()
        watched()
        y+=4
        for (k,v) in nodes where !used.contains(k) {v.isHidden=true}
        let area=usableArea
        let top=min(area.maxY,win.frame.maxY)
        let h=min(headroom,header+y)
        let frame=NSRect(x:min(max(area.minX,win.frame.minX),area.maxX-380),y:max(area.minY,top-h),width:380,height:h)
        if win.frame != frame {win.setFrame(frame,display:true)}
        scroll.frame=NSRect(x:0,y:header,width:380,height:h-header)
        body.frame=NSRect(x:0,y:0,width:380,height:y)
        scroll.contentView.scroll(to:NSPoint(x:0,y:min(max(0,y-h+header),old.y)))
        scroll.reflectScrolledClipView(scroll.contentView)
        if banner.isVisible {banner.place(near:win)}
    }
    func settings(_ limit:Double){
        let customLabel=ui("Custom","自定义")
        let seg=node("threshold",{Choice(labels:["85%","90%",customLabel],trackingMode:.selectOne,target:self,action:#selector(setLimit(_:)))},NSRect(x:17,y:y,width:346,height:29))
        seg.setLabel(customLabel,forSegment:2)
        seg.segmentDistribution = .fillEqually
        seg.selectedSegment=custom || (limit != 85 && limit != 90) ? 2 : limit==85 ? 0:1
        seg.isEnabled=pending.isEmpty && ready;y+=36
        if seg.selectedSegment==2 {
            field("custom",ui("0.01 to 100","0.01 到 100"),fmt(limit),215)
            btn("saveLimit",ui("Apply %","应用 %"),false,NSRect(x:240,y:y-37,width:120,height:30)){[self] in
                guard let n=Double(value("custom")),n>=0.01,n<=100 else{error=ui("Enter 0.01 to 100","请输入 0.01 到 100");render();return}
                apply(n)
            }
        }
    }
    @objc func setLimit(_ seg:NSSegmentedControl){
        activate(seg)
        if seg.selectedSegment==2 {custom=true;render()} else {apply(seg.selectedSegment==0 ? 85:90)}
    }
    func apply(_ n:Double){
        if editor=="global" {request(["op":"limit","limit":n],"保存比例"){[self] _ in limit=n;custom=false;tick()}}
        else {saveRule(n,editEnabled)}
    }
    func request(_ x:Row,_ title:String,_ done:@escaping(Row)->Void){
        guard pending.isEmpty else{return}
        let focused=win.firstResponder as? NSControl
        revision+=1;pending=title;error="";render()
        let temporary=win.firstResponder
        api.ask(x){[self] r in
            pending=""
            if r["failed"] != nil {error=ui("Not saved. Try again.","未保存，请重试");tick()}
            else {done(r)}
            let restore=win.firstResponder===temporary
            render()
            if restore,let focused=focused,focused.window===win,focused.canBecomeKeyView,
               focused.superview is InlineEditor {win.makeFirstResponder(focused)}
        }
    }
    func tick(){
        if polling || writes>0 || !pending.isEmpty{return}
        let start=revision
        polling=true
        api.ask(["op":"tick","full":true,"picker":true]){[self] r in
            polling=false
            if let items=r["items"] as? [Row] {receive(items)}
            guard revision==start else {tick();return}
            guard pending.isEmpty else{return}
            let refreshError=ui("Refresh failed. Retrying…","暂时无法刷新，正在重试")
            guard let items=r["items"] as? [Row] else{error=refreshError;render();return}
            if error==refreshError {error=""}
            ui=InterfaceLanguage(rawValue:r["language"] as? String ?? "") ?? .english
            let initial = !ready
            var seen=Set<String>()
            targets=items.filter{r in
                guard let key=r["id"] as? String,r["unavailable"] as? Bool != true else{return false}
                return seen.insert(key).inserted
            }
            ready=true;enabled=r["enabled"] as? Bool ?? true;limit=r["limit"] as? Double ?? 85
            if initial {expanded.insert("desktop")}
            if !editor.isEmpty && editor != "global" && edited==nil {selectEditor("")}
            updateTree(r)
            reconcile()
            render()
        }
    }
    var projects=[Row](),subs=Set<String>(),manual=Set<String>(),opened=Set<String>()
    var stableRows=[String]()
    func updateTree(_ r:Row){
        candidates=r["candidates"] as? [Row] ?? []
        projects=r["projects"] as? [Row] ?? []
        subs=Set(r["subscriptions"] as? [String] ?? [])
        manual=Set(r["manual"] as? [String] ?? [])

    }
    func list(_ key:String,_ rows:[Entry],_ height:CGFloat,_ action:@escaping(String,Bool)->Void){
        let prior=nodes[key] as? List
        let offset=prior?.contentView.bounds.minY ?? 0
        let v=node(key,{List(frame:NSRect(x:0,y:0,width:344,height:height))},NSRect(x:18,y:y,width:344,height:height))
        v.ui=ui;v.summary=key=="watch";v.action=action
        if v.summary {
            v.table.rowHeight=32
            v.editScope={[weak self] key in
                guard let self=self else{return}
                if key.hasPrefix("choose:") {
                    self.folded.remove(String(key.dropFirst(7)))
                    self.chooser=self.chooser==key ? "":key;self.render()
                } else {self.selectEditor(key)}
            }
            let active=panels.filter{!$0.value.isHidden}
            let anchor=lastAnchor.isEmpty ? singleID:lastAnchor
            lastAnchor=""
            var target=offset
            if !anchor.isEmpty,let old=v.rows.firstIndex(where:{$0.id==anchor}),let next=rows.firstIndex(where:{$0.id==anchor}) {
                let previous=rows.prefix(next).reduce(CGFloat(0)){$0+(active[$1.id]?.frame.height ?? 0)}
                target+=CGFloat(next*32)+previous-v.table.rect(ofRow:old).minY
            }
            v.updateSummary(rows,panels:active,height:height,offset:target)
        } else {v.update(rows)}
        y+=height+9
    }
    func change(_ kind:String,_ id:String,off:Bool=false){
        guard !quitting else{return}
        if writes==0 {error=""}
        revision+=1;writes+=1
        api.ask(["op":"switch","kind":kind,"id":id,"off":off]){[self] result in
            writes-=1
            if result["ok"] as? Bool != true {
                error=ui("Not saved. Try again.","更改未保存，请重试")
                let current=revision
                DispatchQueue.main.asyncAfter(deadline:.now()+4){[weak self] in
                    guard let self=self,self.revision==current else{return}
                    self.error="";self.render()
                }
            }
            if writes==0 && quitting {NSApp.reply(toApplicationShouldTerminate:true)}
            else if writes==0 {tick()}
        }
    }
    var editor="",editEnabled=true
    var edited:Row? {
        if let p=projects.first(where:{editor=="project:local:"+($0["id"] as! String) && subs.contains($0["id"] as! String)}) {
            return ["kind":"项目","groupLabel":p["name"]!,"groupRule":p["groupRule"] ?? NSNull()]
        }
        return targets.first{editor=="thread:local:"+($0["id"] as! String) || editor==$0["scope"] as? String}
    }
    func selectEditor(_ key:String){
        guard pending.isEmpty else{return}
        if key.hasPrefix("thread:local:") {
            let id=String(key.dropFirst(13))
            lastAnchor=id
            if panels[id] != nil {
                discard(id)
                editor=panels.values.first?.key ?? ""
                custom=inline.custom
            } else {
                // Keep earlier editors open if closing them would move this row above the scroll origin.
                if let w=nodes["watch"] as? List,let idx=w.rows.firstIndex(where:{$0.id==id}) {
                    var available=w.contentView.bounds.minY
                    for (i,r) in w.rows.enumerated() {
                        guard let p=panels[r.id],!p.custom else{continue}
                        if i>idx {discard(r.id)}
                        else if available>=p.frame.height {available-=p.frame.height;discard(r.id)}
                    }
                }
                let p=InlineEditor();p.key=key;panels[id]=p
                editor=key;custom=false
            }
        } else {editor = editor==key ? "":key;custom=false}
        nodes.removeValue(forKey:"custom")?.removeFromSuperview()
        render()
    }
    func saveRule(_ n:Double,_ active:Bool,inherit:Bool=false){
        guard edited != nil else{return}
        request(["op":"rule","scope":editor,"limit":n,"enabled":active,"inherit":inherit],"保存提醒"){[self] _ in
            custom=false;tick()
        }
    }
    func reminderControls(){
        let head=(editor=="global" ? "⌄  ":"›  ")+ui("Global alert  ","全局提醒  ")+fmt(limit)+"%"+(enabled ? "":ui(" · Off"," · 总关"))
        btn("global",head,false,NSRect(x:18,y:y,width:290,height:29)){[self] in selectEditor("global")}
        let button=nodes["global"] as! Button
        button.layer?.backgroundColor=NSColor.systemBlue.withAlphaComponent(0.13).cgColor
        let control=node("enabled",{Switch()},NSRect(x:318,y:y+1,width:44,height:27))
        control.state=enabled ? .on:.off
        control.setAccessibilityLabel(ui("Enable all alerts","全局提醒总开关"))
        control.run={[self] v in request(["op":"enabled","enabled":v],"保存提醒"){[self] _ in enabled=v;tick()}}
        control.target=control;control.action=#selector(Switch.fire)
        control.isEnabled=ready && pending.isEmpty
        y+=37
        if editor=="global" {settings(limit);return}
        if singleID.isEmpty {ruleControls()}
    }
    func ruleControls(){
        guard !editor.isEmpty,let r=edited else{return}
        let single=editor.hasPrefix("thread:")
        let group=r["groupRule"] as? Row
        let own=single ? r["own"] as? Row:group
        let parent=single ? group:nil
        let inherited=parent?["limit"] as? Double ?? limit
        let n=own?["limit"] as? Double ?? inherited
        editEnabled=own?["enabled"] as? Bool ?? parent?["enabled"] as? Bool ?? true
        let kind=r["kind"] as? String ?? ""
        if !single {
        let heading=ui.scopeName(kind)+" · "+(r["groupLabel"] as! String)
        btn("editTitle","⌄  "+heading.components(separatedBy:.newlines).joined(separator:" "),false,NSRect(x:18,y:y,width:344,height:26)){[self] in selectEditor("")}
        let title=nodes["editTitle"] as! Button
        title.alignment = .left;title.toolTip=heading;title.cell?.lineBreakMode = .byTruncatingTail
        title.layer?.backgroundColor=NSColor.clear.cgColor
        y+=30
        }
        let parentName=ui.scopeName(single && !kind.isEmpty ? kind:"全局")
        let follow=ui("Follow "+parentName.lowercased(),"跟随"+parentName)
        let separate=ui("Set separately","单独设置")
        let seg=node("mode",{Choice(labels:[follow,separate],trackingMode:.selectOne,target:self,action:#selector(modeChanged(_:)))},NSRect(x:17,y:y,width:346,height:28))
        seg.segmentDistribution = .fillEqually;seg.setLabel(follow,forSegment:0);seg.setLabel(separate,forSegment:1)
        seg.selectedSegment=own==nil ? 0:1;seg.isEnabled=pending.isEmpty;y+=34
        if own != nil {
            let status=editEnabled ? (enabled ? ui("Alerts on","提醒已开"):ui("Saved · Global alerts off","已设置 · 总开关已关")):ui("Muted here","此处静音")
            flip("local",status,editEnabled){[self] v in saveRule(n,v)}
            settings(n)
        }
    }
    @objc func modeChanged(_ sender:NSSegmentedControl){
        activate(sender)
        guard let r=edited else{return}
        let parent=editor.hasPrefix("thread:") ? r["groupRule"] as? Row:nil
        saveRule(parent?["limit"] as? Double ?? limit,parent?["enabled"] as? Bool ?? true,inherit:sender.selectedSegment==0)
    }
    var folded=Set<String>(),chooser=""
    var fullTree=[Entry]()
    func visibleRows(_ input:[Entry],_ show:(String)->Bool)->[Entry] {
        var hidden=Int.max
        return input.filter { r in
            guard r.level<=hidden else{return false}
            hidden=r.group && !show(r.id) ? r.level:Int.max
            return true
        }
    }
    func monitoredRows()->[Entry] {
        var heads=[Entry](),children=[String:[Row]](),seen=Set<String>()
        let selected=Dictionary(uniqueKeysWithValues:targets.map{($0["id"] as! String,$0)})
        var all=[Entry]()
        for r in fullTree {
            if r.group {
                heads.removeAll{$0.level>=r.level};heads.append(r);all.append(r);continue
            }
            let k=String(r.id.suffix(36))
            guard r.mark==1,let t=selected[k],seen.insert(k).inserted else{continue}
            for h in heads {children[h.id,default:[]].append(t)}
            all.append(Entry(id:k,title:t["name"] as! String,note:"",level:r.level,mark:1))
        }
        let missing=targets.filter{!seen.contains($0["id"] as! String)}
        if !missing.isEmpty {
            all.append(Entry(id:"missing",title:ui("Unavailable in picker","暂不在选择区"),note:"",group:true))
            children["missing"]=missing
            for t in missing {all.append(Entry(id:t["id"] as! String,title:t["name"] as! String,note:"",level:1,mark:1))}
        }
        var output=[Entry]()
        for var r in all {
            if r.group {
                let members=children[r.id] ?? []
                let subscribed=r.id.hasPrefix("p:") && subs.contains(String(r.id.dropFirst(2)))
                guard !members.isEmpty || subscribed else{continue}
                if r.id.hasPrefix("p:") && r.level==0 && projects.filter({$0["name"] as? String==r.title}).count>1 {
                    r.title+=" · "+String(r.id.dropFirst(2).suffix(6))
                }
                r.open = !folded.contains(r.id);r.mark = -1;r.note=""
                var scopes=[String:Row](),order=[String]()
                if r.level==0 {
                    for t in members {
                        guard let key=t["scope"] as? String,!key.isEmpty,scopes[key]==nil else{continue}
                        scopes[key]=t;order.append(key)
                    }
                    if subscribed && order.isEmpty {
                        let id=String(r.id.dropFirst(2)),key="project:local:"+id
                        scopes[key]=projects.first{$0["id"] as? String==id};order.append(key)
                    }
                }
                func configure(_ e:inout Entry,_ key:String) {
                    let rule=scopes[key]?["groupRule"] as? Row
                    e.scope=key;e.source=rule==nil ? "全局":"项目"
                    let label=key.hasPrefix("workspace:") ? ui("Workspace alert ","工作区提醒 "):ui("Project alert ","项目提醒 ")
                    e.badge=label+(rule?["enabled"] as? Bool==false ? ui("muted","静音"):fmt(rule?["limit"] as? Double ?? limit)+"%")+" ›"
                }
                if order.count==1 {configure(&r,order[0])}
                if order.count>1 {
                    r.scope="choose:"+r.id
                    let label=order.allSatisfy{$0.hasPrefix("workspace:")} ? ui("Workspace alerts ","工作区提醒 "):ui("Group alerts ","分组提醒 ")
                    r.badge=label+String(order.count)+(chooser==r.scope && r.open ? " ⌄":" ›")
                }
                if subscribed && members.isEmpty {r.title+=ui(" · Following"," · 跟随中")}
                output.append(r)
                if order.count>1 && chooser==r.scope {
                    for key in order {
                        var option=Entry(id:"option:"+key,title:scopes[key]?["groupLabel"] as? String ?? "",note:"",group:true,level:1,mark:-1)
                        configure(&option,key);output.append(option)
                    }
                }
            } else if let t=selected[r.id] {
                r.detail=t["detail"] as? String ?? ""
                r.hot=yellow.contains(r.id)
                r.note=(located==r.id ? "→ ":r.hot ? "• ":"")+(t["phase"] as? String=="记录不可用" ? ui("Unavailable","记录不可用"):amount(t))
                r.source=t["source"] as? String ?? "全局"
                let state = !enabled ? ui(" off","总关"):t["effective"] as? Bool==true ? "":ui(" muted","静音")
                r.badge=ui.scopeName(r.source)+ui(" ","")+fmt(t["threshold"] as? Double ?? limit)+"%"+state
                output.append(r)
            }
        }
        return visibleRows(output){!folded.contains($0)}
    }
    func watched(){
        let open=expanded.contains("desktop")
        let total=ui("Monitoring \(targets.count)","已监测 \(targets.count) 条")
        let title=(open ? "⌄  ":"›  ")+total+(yellow.isEmpty || !error.isEmpty ? "":ui("   ·   Threshold reached","   ·   达到提醒比例"))
        btn("desktop",title,false,NSRect(x:19,y:y,width:342,height:29)){[self] in
            if expanded.remove("desktop")==nil {expanded.insert("desktop")}
            render()
        }
        let count=nodes["desktop"] as! Button
        count.layer?.backgroundColor=NSColor.clear.cgColor
        count.alignment = .left;count.font = .systemFont(ofSize:15,weight:.semibold)
        if !error.isEmpty {label("error",error,13,false,.systemRed,NSRect(x:177,y:y+5,width:185,height:23))}
        y+=34
        if open {reminderControls()}
        if open && (!targets.isEmpty || !subs.isEmpty) {
            let rows=monitoredRows()
            // Keep the same viewport in both states. Only clip at the screen edge.
            let saved=y,active=editor
            if !singleID.isEmpty {inline.custom=custom}
            var extra:CGFloat=0
            for (id,p) in panels {
                guard rows.contains(where:{$0.id==id}) else {p.isHidden=true;continue}
                editor=p.key;custom=p.custom
                p.isHidden=false;p.frame.size.width=326
                inRow=true;y=6
                ruleControls()
                p.enabled=editEnabled
                p.frame.size.height=y+2
                extra+=p.frame.height
                inRow=false;y=saved
            }
            editor=active
            if !singleID.isEmpty {custom=inline.custom;editEnabled=inline.enabled}
            let desired=CGFloat(min(10,rows.count)*32+2)+extra
            let height=min(desired,max(66,headroom-48-y-13))
            list("watch",rows,height){[self] id,box in
                if let h=rows.first(where:{$0.id==id}),h.group {
                    if id.hasPrefix("option:"){selectEditor(h.scope);return}
                    if folded.remove(id)==nil {folded.insert(id)}
                    render();return
                }
                guard box else {selectEditor("thread:local:"+id);return}
                let now=ProcessInfo.processInfo.systemUptime
                guard now-lastRemoval>NSEvent.doubleClickInterval else{return}
                lastRemoval=now
                change("thread",id,off:true)
            }
        }
    }
    func picker(){
        let picking=expanded.contains("picker")
        btn("add",(picking ? "⌄  ":"›  ")+ui("Select chats","选择区")){[self] in
            if picking {endPicking();render()}else{scan()}
        }
        let head=nodes["add"] as! Button
        head.alignment = .left;head.font = .systemFont(ofSize:15,weight:.semibold)
        head.layer?.backgroundColor=NSColor.clear.cgColor
        let included=Set(targets.compactMap{$0["id"] as? String})
        func ids(_ r:Row)->[String]{r["projects"] as? [String] ?? []}
        var rows=[Entry]()
        func leaf(_ r:Row,_ prefix:String,_ level:Int){
            let key=r["id"] as! String
            if r["unavailable"] as? Bool==true {
                rows.append(Entry(id:prefix+"/"+key,title:r["name"] as! String,note:"",level:level,mark:-2,locked:true))
                return
            }
            let state=manual.contains(key) ? ui("Selected   ","单独监测   "):included.contains(key) ? ui("Via project   ","随项目   "):!subs.isDisjoint(with:ids(r)) ? ui("Excluded   ","已单独关闭   "):""
            let note=state+(r["detail"] as? String ?? "")
            rows.append(Entry(id:prefix+"/"+key,title:r["name"] as! String,note:note,level:level,mark:included.contains(key) ? 1:0))
        }
        func group(_ key:String,_ title:String,_ entries:[Row],_ project:String?=nil,_ level:Int=0){
            let checked=project.map{subs.contains($0)} ?? false
            let n=entries.filter{included.contains($0["id"] as! String)}.count
            let state=checked ? ui("Includes future chats","含以后新增"):n>0 ? ui("\(n) monitored","监测 \(n) 条"):""
            let supported=entries.filter{$0["unavailable"] as? Bool != true}.count
            var note=ui(entries.count==1 ? "1 chat":"\(entries.count) chats","\(entries.count) 条")
            if supported != entries.count {note+=ui(" · \(supported) available"," · 可监测 \(supported) 条")}
            if !state.isEmpty {note+=" · "+state}
            if project != nil && projects.filter({$0["name"] as? String==title}).count>1 {note+="   ·   "+String(project!.suffix(6))}
            rows.append(Entry(id:key,title:title,note:note,group:true,open:opened.contains(key),level:level,mark:project==nil ? -1:checked ? 1:n>0 ? 2:0))
            do {
                if entries.isEmpty && project != nil {
                    rows.append(Entry(id:key+"/empty",title:ui("No local chats linked yet","暂无可确认归属的本地对话"),note:ui("Only local chats with usage data qualify","仅跟随本机可监测的对话"),level:1,mark:-1,locked:true))
                }
                let ordinary=entries
                if level==0 && key != "pins" {
                    var sections=Set<String>()
                    for r in ordinary {
                        let section=r["section"] as? String ?? ""
                        if section.isEmpty {leaf(r,key,1)}
                        else if sections.insert(section).inserted {group(key+":"+section,r["sectionName"] as! String,ordinary.filter{$0["section"] as? String==section},nil,1)}
                    }
                } else {for r in ordinary {leaf(r,key,level+1)}}
            }
        }
        let other=candidates.filter{ids($0).isEmpty && $0["pinned"] as? Bool != true}
        if !other.isEmpty {group("other",ui("Recent","最近"),other)}
        let pinned=candidates.filter{$0["pinned"] as? Bool==true}
        if !pinned.isEmpty {group("pins",ui("Pinned","置顶"),pinned)}
        for p in projects {
            let id=p["id"] as! String
            group("p:"+id,p["name"] as! String,candidates.filter{ids($0).contains(id)},id)
        }
        if !picking && singleID.isEmpty {stableRows=[]}
        if !stableRows.isEmpty {
            // Keep the reading order within each expanded group until it closes.
            let rank=Dictionary(stableRows.enumerated().map{($0.element,$0.offset)},uniquingKeysWith:min)
            var begin=0
            while begin<rows.count {
                if rows[begin].group {begin+=1;continue}
                var end=begin+1
                while end<rows.count && !rows[end].group && rows[end].level==rows[begin].level {end+=1}
                let sorted=rows[begin..<end].sorted{(rank[$0.id] ?? Int.max)<(rank[$1.id] ?? Int.max)}
                rows.replaceSubrange(begin..<end,with:sorted)
                begin=end
            }
        }
        fullTree=rows
        if picking || !singleID.isEmpty {stableRows=rows.map{$0.id}}
        guard picking else{return}
        rows=visibleRows(rows){opened.contains($0)}
        if rows.isEmpty {label("empty",ui("No local chats or projects","暂无本地对话或项目"))}
        else {list("tree",rows,min(treeHeight,CGFloat(rows.count*44+4))){[self] id,box in
            guard let r=rows.first(where:{$0.id==id}),!r.locked else{return}
            if r.group {
                if box && r.mark>=0 {change("project",String(id.dropFirst(2)))}
                else {
                    if opened.remove(id)==nil {opened.insert(id)}
                    render()
                }
            } else {change("thread",String(id.suffix(36)))}
        }}
    }
    private var usableArea:NSRect {
        let area=(win.screen ?? NSScreen.main!).visibleFrame.insetBy(dx:6,dy:6)
        return area
    }
    private var headroom:CGFloat {
        let area=usableArea
        return min(area.height,max(min(171,area.height),win.frame.maxY-area.minY))
    }
    private var treeHeight:CGFloat {
        // Reserve the normal ten-row monitor viewport. Keep this budget stable
        // while toggling selection, so the picker never moves under the pointer.
        let fixed:CGFloat=48+y+9+34+37+13
        let available=headroom-fixed
        let preferred=max(3,min(6,floor((available-322-4)/44)))
        return min(4+44*preferred,max(92,available-66))
    }
    var pickerEpoch=0
    func endPicking(){
        pickerEpoch+=1
        expanded.remove("picker");if singleID.isEmpty {stableRows=[]};error=""
        (nodes["tree"] as? List)?.contentView.scroll(to:.zero)
    }
    func scan(){
        let epoch=pickerEpoch
        request(["op":"tree"],"读取项目"){[self] r in
            guard epoch==pickerEpoch && win.isVisible else{return}
            if singleID.isEmpty {editor="";custom=false};updateTree(r);expanded.insert("picker");expanded.insert("desktop")
        }
    }

}
class Switch:NSSwitch {
    override var canBecomeKeyView:Bool {isEnabled && !isHiddenOrHasHiddenAncestor}
    var run:(Bool)->Void={_ in}
    @objc func fire(){run(state == .on)}
}
let lock=open(runtime.appendingPathComponent("panel.lock").path,O_CREAT|O_RDWR,0o600)
if lock<0 || flock(lock,LOCK_EX|LOCK_NB) != 0 {exit(0)}
let app=NSApplication.shared
if CommandLine.arguments.contains("--dark") {app.appearance=NSAppearance(named:.darkAqua)}
let delegate=App()
app.setActivationPolicy(.accessory)
app.delegate=delegate
app.run()

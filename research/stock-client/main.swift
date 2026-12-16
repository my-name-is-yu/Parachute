import AppKit

let app = NSApplication.shared
let name = ProcessInfo.processInfo.processName
let args = CommandLine.arguments
let folder = Bundle.main.bundleURL.deletingLastPathComponent()
let file = folder.appendingPathComponent("\(name)-\(UUID().uuidString).jsonl")
FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
let output = try! FileHandle(forWritingTo: file)
let start = ProcessInfo.processInfo.systemUptime
var phase = ""
let rect = NSRect(x: 0, y: 0, width: 460, height: 358)
final class Panel: NSPanel {
    override var canBecomeKey: Bool { false }
}
let panel = args.contains("panel") || name == "PinePanel"
let win: NSWindow = panel
    ? Panel(contentRect: rect, styleMask: [.titled,.closable,.nonactivatingPanel], backing: .buffered, defer: false)
    : NSWindow(contentRect: rect, styleMask: [.titled,.closable], backing: .buffered, defer: false)
let root = win.contentView!
let field = Field(frame: NSRect(x: 22,y: 30,width: 416,height: 28))
func log(_ event: String, _ target: String = "", _ extra: [String:Any] = [:]) {
    let entry: [String:Any] = [
        "phase": phase,
        "fieldResponder": field.currentEditor().map { win.firstResponder === $0 } ?? false,
        "ms": Int((ProcessInfo.processInfo.systemUptime-start)*1000),
        "event": event, "target": target, "active": app.isActive, "key": win.isKeyWindow,
        "contained": args.contains("virtual") && onLab(),
        "visible": win.occlusionState.contains(.visible), "space": win.isOnActiveSpace,
        "editing": field.currentEditor() != nil,
        "marked": (field.currentEditor() as? NSTextView)?.hasMarkedText() ?? false
    ]
    var data = try! JSONSerialization.data(withJSONObject: entry.merging(extra) { a,_ in a },options:.sortedKeys)
    data.append(10)
    output.write(data)
}
class Field: NSTextField {
    override func setAccessibilityValue(_ value: Any?) {
        log("axSet","field")
        super.setAccessibilityValue(value)
        check()
    }
    func check() { log("change","field",["match":stringValue == "pine42"]) }
}
class Standard: NSButton {
    override func accessibilityPerformPress() -> Bool {
        log("axPress","standard")
        return super.accessibilityPerformPress()
    }
    @objc func fire() { title = "Standard ✓"; log("hit","standard") }
}
func paint(_ title: String, _ box: NSRect, _ color: NSColor) {
    color.setFill()
    NSBezierPath(roundedRect: box.insetBy(dx: 3,dy: 3), xRadius: 9,yRadius: 9).fill()
    let text = NSAttributedString(string: title,attributes:[.font:NSFont.boldSystemFont(ofSize:16),.foregroundColor:NSColor.white])
    text.draw(at:NSPoint(x:box.midX-text.size().width/2,y:box.midY-text.size().height/2))
}
let ink = NSColor(calibratedRed:0.12,green:0.25,blue:0.39,alpha:1)
let done = NSColor(calibratedRed:0,green:0.46,blue:0.36,alpha:1)
class Tile: NSView {
    var label = ""
    var pressed = false
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) { paint(label + (pressed ? " ✓" : ""),bounds,pressed ? done : ink) }
    func fire() { pressed = true; needsDisplay = true; log("hit",label) }
    override func mouseDown(with event:NSEvent) { fire() }
}
class Accessible: Tile, NSAccessibilityButton {
    override func isAccessibilityElement() -> Bool { true }
    override func mouseEntered(with event: NSEvent) { log("enter","Echo") }
    override func mouseExited(with event: NSEvent) { log("exit","Echo") }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { log("axLabel",label); return label }
    override func accessibilityPerformPress() -> Bool { log("axPress",label); fire(); return true }
}

// The source never joins the window list on screen. Only its view bitmap is copied.
let strip = NSRect(x:0,y:0,width:420,height:62)
let source = NSWindow(contentRect:strip,styleMask:.borderless,backing:.buffered,defer:false)
class Board: NSView {
    var tiles = ["Moon","Star","Sun","Rain"].shuffled()
    var selected = Set<String>()
    override func draw(_ dirtyRect:NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        for (i,t) in tiles.enumerated() {
            paint(t + (selected.contains(t) ? " ✓" : ""), NSRect(x:i*105,y:0,width:105,height:62),selected.contains(t) ? done : ink)
        }
    }
}
let board = Board(frame:strip)
class Mirror: NSView {
    var image: NSBitmapImageRep!
    func refresh() {
        image = board.bitmapImageRepForCachingDisplay(in:strip)!
        board.cacheDisplay(in:strip,to:image)
        needsDisplay = true
        log("frame","mirror",["tiles":board.tiles])
    }
    override func draw(_ dirtyRect:NSRect) { image.draw(in:bounds) }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    override func mouseDown(with event:NSEvent) {
        let p = convert(event.locationInWindow,from:nil)
        guard bounds.contains(p) else { return }
        let tile = board.tiles[Int(p.x/105)]
        log("hit",tile)
        board.selected.insert(tile)
        if tile == "Moon" {
            let previous = board.tiles.firstIndex(of:"Star")
            repeat { board.tiles.shuffle() } while board.tiles.firstIndex(of:"Star") == previous
        }
        refresh()
    }
}
class RelayView: NSView {
    var count = -1
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect:NSRect) {
        paint(count < 0 ? "Waiting" : "Orchid \(count)",bounds,count > 0 ? done : ink)
    }
    func update() {
        guard let value = try? String(contentsOf:folder.appendingPathComponent("count"),encoding:.utf8),
              let next = Int(value), (0...2).contains(next), next != count else { return }
        count = next
        log("readback","Orchid",["count":count])
        needsDisplay = true
    }
    override func mouseDown(with event:NSEvent) {
        guard (0...1).contains(count), onLab() else { return }
        let request = folder.appendingPathComponent("press-\(count)")
        do {
            try Data().write(to:request,options:.withoutOverwriting)
            log("request","Orchid",["count":count])
        } catch { log("reject","Orchid") }
    }
}
class Pad: NSView {
    var armed = false, dragged = false, scrolled = false
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect:NSRect) {
        paint(dragged ? "Drag ✓" : "Drag   ●                         →                         ◎",bounds,dragged ? done : ink)
        if scrolled { paint("↕ ✓",NSRect(x:350,y:0,width:70,height:bounds.height),done) }
    }
    override func mouseDown(with e:NSEvent) { armed = convert(e.locationInWindow,from:nil).x < 140 }
    override func mouseUp(with e:NSEvent) {
        let p = convert(e.locationInWindow,from:nil)
        if armed && bounds.contains(p) && p.x > 280 { dragged = true; log("hit","drag"); needsDisplay = true }
        armed = false
    }
    override func scrollWheel(with e:NSEvent) {
        if !scrolled && e.scrollingDeltaY != 0 { scrolled = true; log("hit","scroll"); needsDisplay = true }
    }
}

app.setActivationPolicy(args.contains("accessory") ? .accessory : .regular)
win.title = name + (panel ? " Panel" : " Lab")
win.isReleasedWhenClosed = false
win.hidesOnDeactivate = false
win.isRestorable = false
func caption(_ value:String,_ y:Int) {
    let label = NSTextField(labelWithString:value)
    label.frame = NSRect(x:24,y:y,width:412,height:20)
    root.addSubview(label)
}
caption("01    Controls",325)
let button = Standard(title:"Standard",target:nil,action:#selector(Standard.fire))
button.frame = NSRect(x:17,y:271,width:140,height:46)
button.target = button
root.addSubview(button)
let pixel = Tile(frame:NSRect(x:160,y:271,width:140,height:46))
pixel.label = "Pixel"
pixel.setAccessibilityElement(false)
root.addSubview(pixel)
let echo = Accessible(frame:NSRect(x:300,y:271,width:140,height:46))
echo.label = "Echo"
root.addSubview(echo)
caption("02    Mirror   /   live tiles",239)
source.contentView = board
let mirror = Mirror(frame:strip.offsetBy(dx:20,dy:173))
mirror.setAccessibilityElement(false)
root.addSubview(mirror)
caption(args.contains("relay") ? "03    Chrome relay" : "03    Drag and scroll",145)
let pad = Pad(frame:NSRect(x:20,y:88,width:420,height:54))
pad.setAccessibilityElement(false)
let relay = RelayView(frame:pad.frame)
if args.contains("relay") {
    relay.setAccessibilityElement(false)
    root.addSubview(relay)
    _ = Timer.scheduledTimer(withTimeInterval:0.1,repeats:true) { _ in relay.update() }
} else { root.addSubview(pad) }
field.placeholderString = args.contains("human") ? "ここで「か」を未確定のまま待つ" : "Test input"
field.isEditable = !panel
field.isAutomaticTextCompletionEnabled = false
root.addSubview(field)
let nc = NotificationCenter.default
for n in [NSWindow.didBecomeKeyNotification,NSWindow.didResignKeyNotification,NSWindow.didChangeOcclusionStateNotification,NSWindow.didChangeScreenNotification,NSWindow.willCloseNotification] as [Notification.Name] {
    nc.addObserver(forName:n, object:win,queue:.main) { _ in
        log(n.rawValue)
        if n == NSWindow.willCloseNotification { DispatchQueue.main.async { app.terminate(nil) } }
    }
}
for n in [NSApplication.didBecomeActiveNotification,NSApplication.didResignActiveNotification] {
    nc.addObserver(forName:n,object:app,queue:.main) { _ in log(n.rawValue) }
}
nc.addObserver(forName:NSControl.textDidChangeNotification,object:field,queue:.main) { _ in field.check() }
if args.contains("trace") {
    win.acceptsMouseMovedEvents = true
    let tracking = NSTrackingArea(rect:echo.bounds, options:[.activeAlways,.mouseEnteredAndExited,.inVisibleRect], owner:echo)
    echo.addTrackingArea(tracking)
}
if name == "PineControl" && args.contains("cues") {
    field.placeholderString = "ここをクリックし、あいうえおを繰り返す"
    let cue = NSTextField(wrappingLabelWithString:"送信直後から入力。代理の初回操作まで入力を続けてください")
    cue.frame = NSRect(x:16,y:164,width:428,height:159)
    cue.font = .boldSystemFont(ofSize:22)
    cue.drawsBackground = true
    cue.backgroundColor = .windowBackgroundColor
    root.addSubview(cue)
    var began: Double?
    var last = -1
    var moveTime = 0.0
    let messages = ["入力欄で「あいうえお」を連続入力", "入力を止め、この説明の上でマウスを動かすだけ", "この説明の上にカーソルがあればスクロールだけ", "この説明の上にカーソルがあれば1回だけクリック", "終了。手を止めてください"]
    _ = NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.mouseMoved]) { e in
        guard e.window === win else { return e }
        if e.type == .keyDown && field.currentEditor() != nil && began == nil && !args.contains("sync") {
            began = ProcessInfo.processInfo.systemUptime
        }
        if e.type == .mouseMoved && began != nil && e.timestamp-moveTime > 0.05 {
            moveTime = e.timestamp
            log("move")
        }
        return e
    }
    _ = Timer.scheduledTimer(withTimeInterval:0.1,repeats:true) { timer in
        if began == nil && args.contains("sync") &&
            FileManager.default.fileExists(atPath:folder.appendingPathComponent("refresh/go").path) {
            began = ProcessInfo.processInfo.systemUptime
        }
        guard let began else { return }
        let elapsed = ProcessInfo.processInfo.systemUptime-began
        let i = [8,12,16,20].filter { elapsed >= Double($0) }.count
        if i != last {
            cue.stringValue = messages[i]
            log("cue",String(i))
            last=i
            if i == 4 { timer.invalidate() }
        }
    }
}
if name == "PineControl" && args.contains("keyboardTrial") {
    let trial = args.last!
    let page = folder.appendingPathComponent("refresh/page.jsonl")
    let cue = NSTextField(wrappingLabelWithString:"")
    cue.frame = NSRect(x:16,y:88,width:430,height:235)
    cue.font = .boldSystemFont(ofSize:21)
    cue.drawsBackground = true
    cue.backgroundColor = .windowBackgroundColor
    root.addSubview(cue)
    field.placeholderString = "送信後、ここで「あいうえお」を繰り返す"
    var began: Double?
    var count = 0
    var finished = false
    var lastClicks = -1
    _ = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { e in
        if !finished && e.window === win && field.currentEditor() != nil {
            if began == nil {
                began = ProcessInfo.processInfo.systemUptime
                log("typingStart")
            }
            count += 1
        }
        return e
    }
    _ = Timer.scheduledTimer(withTimeInterval:0.2,repeats:true) { timer in
        guard let rows = try? String(contentsOf:page,encoding:.utf8) else { return }
        let clicks = rows.split(separator:"\n").filter { line in
            guard let r = try? JSONSerialization.jsonObject(with:Data(line.utf8)) as? [String:Any] else { return false }
            return r["trial"] as? String == trial && r["kind"] as? String == "click"
        }.count
        if lastClicks != clicks { log("pageClicks",String(clicks)); lastClicks = clicks }
        let left = 30 - Int(began.map { ProcessInfo.processInfo.systemUptime-$0 } ?? 0)
        let title: String
        if left <= 0 || clicks >= 7 {
            title = "終了　入力を止めてください"
            finished = true
            timer.invalidate()
            log("typingEnd")
        } else if began != nil {
            title = "入力中　残り最大 \(left) 秒"
        } else {
            title = "送信準備　Skydive に一度だけ送信"
        }
        cue.stringValue = "\(title)\n\nChrome の操作成功　\(clicks) / 7\nキー押下　\(count) 回\n\n一時停止が出たら入力を終了。\n再開や再送は不要です。"
    }
}
let events: [NSEvent.EventType:String] = [.leftMouseDown:"down",.leftMouseUp:"up",.leftMouseDragged:"drag",.scrollWheel:"wheel",.keyDown:"keyDown",.keyUp:"keyUp"]
let monitor = NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.leftMouseUp,.leftMouseDragged,.scrollWheel,.keyDown,.keyUp]) { e in
    guard e.window === win, let kind = events[e.type] else { return e }
    if kind.hasPrefix("key") {
        if field.currentEditor() != nil { log(kind,"field") }
    } else {
        let p = root.convert(e.locationInWindow,from:nil)
        if root.bounds.contains(p) {
            let target = [(button as NSView,"standard"),(pixel,"Pixel"),(echo,"Echo"),(mirror,"mirror"),(pad,args.contains("relay") ? "relay" : "pad"),(field,"field")].first { $0.0.frame.contains(p) }?.1 ?? "other"
            let global = win.convertPoint(toScreen:e.locationInWindow)
            let mouse = NSEvent.mouseLocation
            log(kind,target,["x":Int(p.x),"y":Int(p.y),"near":hypot(global.x-mouse.x,global.y-mouse.y)<4])
        }
    }
    return e
}
let virtual = args.contains("virtual")
func isLab(_ screen: NSScreen) -> Bool {
    guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else { return false }
    return screen.localizedName == "Pine Lab" && CGDisplayVendorNumber(id) == 0x5052 &&
        CGDisplayModelNumber(id) == 73 && CGDisplayIsMain(id) == 0 && CGDisplayIsInMirrorSet(id) == 0
}
guard let display = virtual ? NSScreen.screens.first(where:isLab) : NSScreen.screens.first else {
    log("noDisplay"); exit(3)
}
let area = display.visibleFrame
win.setFrameTopLeftPoint(NSPoint(x:name == "PineCodex" || args.contains("left") ? area.minX+20 : area.maxX-win.frame.width-20,y:area.maxY-20))
log("start",panel ? "panel":"window",["accessory":app.activationPolicy() == .accessory,"uptimeMs":Int(start*1000),"os":ProcessInfo.processInfo.operatingSystemVersionString,"screens":NSScreen.screens.count])
mirror.refresh()
if name == "PineControl" {
    win.setFrame(win.frame.insetBy(dx:-10,dy:-10),display:false)
    win.backgroundColor = .white
    win.isOpaque = true
}
if name == "PineControl" && args.contains("cover") {
    win.styleMask = .borderless
    win.setFrame(NSRect(x:area.minX+2,y:area.maxY-430,width:498,height:430),display:true)
    if args.contains("floating") { win.level = .floating } else { win.ignoresMouseEvents = true }
    win.orderFront(nil)
    DispatchQueue.main.asyncAfter(deadline:.now()+90) { app.terminate(nil) }
} else if name == "PineControl" && args.contains("human") {
    win.orderFrontRegardless()
} else { win.orderBack(nil) }
func onLab() -> Bool {
    MainActor.assumeIsolated {
        guard let screen = win.screen, isLab(screen), screen.frame.contains(win.frame) else { return false }
        return !NSScreen.screens.contains { $0 != screen && $0.frame.intersects(win.frame) }
    }
}
if virtual {
    _ = Timer.scheduledTimer(withTimeInterval:0.1,repeats:true) { _ in
        if !onLab() { log("outside"); win.orderOut(nil); app.terminate(nil) }
    }
}
log("ready","",["lab":onLab()])
if args.contains("trace") {
    let marker = folder.appendingPathComponent("phase")
    var previous = ""
    _ = Timer.scheduledTimer(withTimeInterval:0.05,repeats:true) { _ in
        let next = (try? String(contentsOf:marker,encoding:.utf8)) ?? ""
        if next != phase && ["describe","point","click","repeat","end","observe","relay","human"].contains(next) {
            phase = next
            log("phase")
        }
        let state = "\(app.isActive) \(win.isKeyWindow) \(win.firstResponder === field.currentEditor())"
        if state != previous { previous = state; log("state") }
    }
}
if name == "PineControl" {
    var previous = false
    _ = Timer.scheduledTimer(withTimeInterval:0.025,repeats:true) { _ in
        let marked = (field.currentEditor() as? NSTextView)?.hasMarkedText() ?? false
        if marked != previous { log("composition","field"); previous = marked }
    }
}
app.run()

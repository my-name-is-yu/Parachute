import AppKit

let app = NSApplication.shared
let name = ProcessInfo.processInfo.processName
let args = CommandLine.arguments
let folder = Bundle.main.bundleURL.deletingLastPathComponent()
let file = folder.appendingPathComponent("\(name)-\(UUID().uuidString).jsonl")
FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
let output = try! FileHandle(forWritingTo: file)
let start = ProcessInfo.processInfo.systemUptime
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
        "ms": Int((ProcessInfo.processInfo.systemUptime-start)*1000),
        "event": event, "target": target, "active": app.isActive, "key": win.isKeyWindow,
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
caption("03    Drag and scroll",145)
let pad = Pad(frame:NSRect(x:20,y:88,width:420,height:54))
pad.setAccessibilityElement(false)
root.addSubview(pad)
field.placeholderString = "Test input"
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
let events: [NSEvent.EventType:String] = [.leftMouseDown:"down",.leftMouseUp:"up",.leftMouseDragged:"drag",.scrollWheel:"wheel",.keyDown:"keyDown",.keyUp:"keyUp"]
let monitor = NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.leftMouseUp,.leftMouseDragged,.scrollWheel,.keyDown,.keyUp]) { e in
    guard e.window === win, let kind = events[e.type] else { return e }
    if kind.hasPrefix("key") {
        if field.currentEditor() != nil { log(kind,"field") }
    } else {
        let p = root.convert(e.locationInWindow,from:nil)
        if root.bounds.contains(p) {
            let target = [(button as NSView,"standard"),(pixel,"Pixel"),(echo,"Echo"),(mirror,"mirror"),(pad,"pad"),(field,"field")].first { $0.0.frame.contains(p) }?.1 ?? "other"
            let global = win.convertPoint(toScreen:e.locationInWindow)
            let mouse = NSEvent.mouseLocation
            log(kind,target,["x":Int(p.x),"y":Int(p.y),"near":hypot(global.x-mouse.x,global.y-mouse.y)<4])
        }
    }
    return e
}
let display = NSScreen.screens.first!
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
} else { win.orderBack(nil) }
log("ready")
if name == "PineControl" {
    var previous = false
    _ = Timer.scheduledTimer(withTimeInterval:0.025,repeats:true) { _ in
        let marked = (field.currentEditor() as? NSTextView)?.hasMarkedText() ?? false
        if marked != previous { log("composition","field"); previous = marked }
    }
}
app.run()

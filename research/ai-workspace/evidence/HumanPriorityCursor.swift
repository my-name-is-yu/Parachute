import AppKit
import CoreVideo
import ScreenCaptureKit

private let humanTag: Int64 = 0x50415248
private let clientTag: Int64 = 0x50415243
private let mouse: [CGEventType] = [.mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged, .scrollWheel]
private func now() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }
private func cursor() -> CGPoint { CGEvent(source: nil)!.location }
private func xy(_ p: CGPoint) -> [CGFloat] { [p.x, p.y] }
private func log(_ kind: String, _ fields: [String: Any] = [:]) {
    let data = try! JSONSerialization.data(withJSONObject: fields.merging(["kind": kind, "t": now()]) { $1 },
                                           options: [.sortedKeys])
    print(String(decoding: data, as: UTF8.self))
    fflush(stdout)
}

private final class Capture: NSObject, SCStreamOutput {
    let point: CGPoint
    var stream: SCStream?
    var finished = false

    init(point: CGPoint) { self.point = point }

    func start(display: CGDirectDisplayID, showsCursor: Bool) async {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let screen = content.displays.first(where: { $0.displayID == display }) else {
                log("capture-unavailable", ["reason": "main display missing"])
                return
            }
            let config = SCStreamConfiguration()
            config.width = screen.width
            config.height = screen.height
            config.pixelFormat = kCVPixelFormatType_32BGRA
            config.queueDepth = 3
            config.showsCursor = showsCursor
            config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
            let stream = SCStream(filter: SCContentFilter(display: screen, excludingWindows: []),
                                  configuration: config, delegate: nil)
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: .main)
            try await stream.startCapture()
            self.stream = stream
            log("capture-ready", ["showsCursor": showsCursor, "rateRequested": 60,
                                  "size": [config.width, config.height], "patch": xy(point)])
        } catch {
            log("capture-unavailable", ["reason": String(describing: error)])
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let buffer = sample.imageBuffer,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                          as? [[SCStreamFrameInfo: Any]])?.first,
              info[.status] as? Int == SCFrameStatus.complete.rawValue else { return }
        guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let data = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return }
        let x = Int(point.x), y = Int(point.y)
        guard x >= 20, y >= 20, x + 30 < CVPixelBufferGetWidth(buffer),
              y + 30 < CVPixelBufferGetHeight(buffer) else { return }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        var hash: UInt64 = 14695981039346656037
        for row in (y - 20)..<(y + 30) {
            for column in ((x - 20) * 4)..<((x + 30) * 4) {
                hash = (hash ^ UInt64(data[row * stride + column])) &* 1099511628211
            }
        }
        log("frame", ["patchHash": String(hash), "presentation": sample.presentationTimeStamp.seconds,
                      "cursor": xy(cursor())])
    }
}

private final class Trial {
    let drive: String
    let ai: CGPoint
    let target: CGRect
    let pids: [String]
    var human: CGPoint
    var phase = "setup"
    var trigger = ""
    var priority = false
    var relay = false
    var started: UInt64 = 0
    var pendingDown: CGPoint?
    var children: [Process] = []
    var disabled = false
    var observations: [String: Int] = [:]

    init(drive: String, human: CGPoint, target: CGRect, pids: [String]) {
        self.drive = drive
        self.human = human
        self.target = target
        self.ai = CGPoint(x: target.minX + 145, y: target.minY + 160)
        self.pids = pids
    }

    func observe(_ mechanism: String) {
        observations[mechanism, default: 0] += 1
        if trigger == mechanism { restore(mechanism) }
    }

    func restore(_ mechanism: String) {
        let from = cursor()
        guard from != human else { return }
        let detection = now()
        let status = CGWarpMouseCursorPosition(human)
        let returned = now()
        log("restore", ["phase": phase, "mechanism": mechanism, "from": xy(from), "after": xy(cursor()),
                        "sinceStimulusNs": detection - started, "callNs": returned - detection,
                        "status": status.rawValue])
    }

    func receive(_ name: String, _ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { disabled = true }
        let tag = event.getIntegerValueField(.eventSourceUserData)
        guard mouse.contains(type), tag == humanTag || tag == clientTag else { return Unmanaged.passUnretained(event) }
        if name == "hid", tag == humanTag, priority {
            if type == .mouseMoved || type == .leftMouseDragged {
                human.x += CGFloat(event.getIntegerValueField(.mouseEventDeltaX))
                human.y += CGFloat(event.getIntegerValueField(.mouseEventDeltaY))
            }
            event.location = human
            restore("hid-human")
        }
        if tag == clientTag, type == .mouseMoved { observe(name) }
        if tag == clientTag {
            log("client-tap", ["phase": phase, "tap": name, "type": type.rawValue,
                               "location": xy(event.location), "cursor": xy(cursor())])
            if name == "session", relay {
                restore("session-client")
                if type == .leftMouseDown { pendingDown = target.contains(event.location) ? event.location : nil }
                if type == .leftMouseUp {
                    if let down = pendingDown, down == event.location {
                        let local = CGPoint(x: down.x - target.minX, y: down.y - target.minY)
                        DispatchQueue.main.async { self.deliver(local) }
                    } else { log("relay-refused", ["phase": phase, "location": xy(event.location)]) }
                    pendingDown = nil
                }
                return nil
            }
        }
        return Unmanaged.passUnretained(event)
    }

    func deliver(_ local: CGPoint) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: drive)
        p.arguments = ["7", "click"] + pids + ["Parachute Cursor B", String(Double(local.x)), String(Double(local.y))]
        p.standardOutput = FileHandle.nullDevice
        do {
            try p.run()
            children.append(p)
            log("relay", ["phase": phase, "local": xy(local)])
        } catch { log("relay-error", ["reason": String(describing: error)]) }
    }
}

private final class TapContext {
    let name: String
    let trial: Trial
    init(_ name: String, _ trial: Trial) { self.name = name; self.trial = trial }
}

private func main() -> Int32 {
    let args = Array(CommandLine.arguments.dropFirst())
    guard args.count == 11, let x = Double(args[4]), let y = Double(args[5]),
          let bx = Double(args[6]), let by = Double(args[7]), let w = Double(args[8]),
          let h = Double(args[9]), ["shows", "omits", "none"].contains(args[10]),
          CGPreflightListenEventAccess(), CGPreflightPostEventAccess(), NSEvent.pressedMouseButtons == 0
    else { return 2 }
    let display = CGMainDisplayID()
    let bounds = CGDisplayBounds(display)
    let home = CGPoint(x: x, y: y)
    let original = cursor()
    let target = CGRect(x: bx, y: by, width: w, height: h)
    guard bounds.insetBy(dx: 90, dy: 40).contains(home), bounds.contains(original),
          !bounds.intersects(target), target.contains(CGPoint(x: bx + 145, y: by + 160)),
          NSWorkspace.shared.frontmostApplication?.processIdentifier == Int32(args[3])
    else { return 3 }
    defer { CGWarpMouseCursorPosition(original) }
    let trial = Trial(drive: args[0], human: home, target: target, pids: Array(args[1...3]))
    let contexts = [TapContext("hid", trial), TapContext("session", trial), TapContext("annotated", trial)]
    var taps: [CFMachPort] = []
    defer { taps.forEach(CFMachPortInvalidate); withExtendedLifetime(contexts) {} }
    for (i, location) in [CGEventTapLocation.cghidEventTap, .cgSessionEventTap, .cgAnnotatedSessionEventTap].enumerated() {
        guard let tap = CGEvent.tapCreate(tap: location, place: .headInsertEventTap,
            options: i == 2 ? .listenOnly : .defaultTap, eventsOfInterest: mouse.reduce(0) { $0 | (1 << $1.rawValue) },
            callback: { _, type, event, data in
                let context = Unmanaged<TapContext>.fromOpaque(data!).takeUnretainedValue()
                return context.trial.receive(context.name, type, event)
            }, userInfo: Unmanaged.passUnretained(contexts[i]).toOpaque()) else { return 4 }
        taps.append(tap)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
    }
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.finishLaunching()
    let monitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { event in
        trial.observations["monitor-all", default: 0] += 1
        if let cg = event.cgEvent, cg.getIntegerValueField(.eventSourceUserData) == clientTag || trial.target.contains(cg.location) {
            trial.observe("monitor")
        }
    }
    defer { if let monitor { NSEvent.removeMonitor(monitor) } }
    let reconfig: CGDisplayReconfigurationCallBack = { _, _, data in
        guard let data else { return }
        let trial = Unmanaged<Trial>.fromOpaque(data).takeUnretainedValue()
        DispatchQueue.main.async { trial.observe("reconfigure") }
    }
    let data = Unmanaged.passUnretained(trial).toOpaque()
    let registration = CGDisplayRegisterReconfigurationCallback(reconfig, data)
    defer { if registration == .success { CGDisplayRemoveReconfigurationCallback(reconfig, data) } }
    var displayLink: CVDisplayLink?
    let linkCode = CVDisplayLinkCreateWithCGDisplay(display, &displayLink)
    var linkRunning = false
    if let displayLink {
        CVDisplayLinkSetOutputCallback(displayLink, { _, _, _, _, _, data in
            guard let data else { return kCVReturnError }
            let trial = Unmanaged<Trial>.fromOpaque(data).takeUnretainedValue()
            DispatchQueue.main.async { trial.observe("display-link") }
            return kCVReturnSuccess
        }, data)
        linkRunning = CVDisplayLinkStart(displayLink) == kCVReturnSuccess
    }
    defer { if linkRunning, let displayLink { CVDisplayLinkStop(displayLink) } }
    let poll = Timer(timeInterval: 0.008, repeats: true) { _ in trial.observe("poll-8ms") }
    RunLoop.main.add(poll, forMode: .common)
    defer { poll.invalidate() }
    log("setup", ["monitor": monitor != nil, "displayLinkStatus": linkCode, "displayLinkRunning": linkRunning,
                  "reconfigureStatus": registration.rawValue, "human": xy(home), "ai": xy(trial.ai)])

    func pump(_ seconds: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }
    let capture = Capture(point: home)
    if args[10] != "none", CGPreflightScreenCaptureAccess() {
        Task { @MainActor in
            await capture.start(display: display, showsCursor: args[10] == "shows")
            capture.finished = true
        }
        let deadline = Date(timeIntervalSinceNow: 10)
        while !capture.finished && Date() < deadline { pump(0.05) }
        guard capture.finished else { log("capture-timeout"); return 5 }
    } else { log("capture-unavailable", ["reason": args[10] == "none" ? "disabled" : "permission"]) }
    defer {
        if let stream = capture.stream {
            var done = false
            Task { @MainActor in try? await stream.stopCapture(); done = true }
            let deadline = Date(timeIntervalSinceNow: 1)
            while !done && Date() < deadline { pump(0.05) }
        }
    }
    let source = CGEventSource(stateID: .hidSystemState)!
    let client = CGEventSource(stateID: .privateState)!
    source.userData = humanTag
    client.userData = clientTag
    func post(_ type: CGEventType, at point: CGPoint, human: Bool, delta: CGPoint = .zero) {
        let event = type == .scrollWheel
            ? CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 1, wheel1: -90, wheel2: 0, wheel3: 0)
            : CGEvent(mouseEventSource: human ? source : client, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
        guard let event else { return }
        event.location = point
        event.setIntegerValueField(.mouseEventDeltaX, value: Int64(delta.x))
        event.setIntegerValueField(.mouseEventDeltaY, value: Int64(delta.y))
        log("post", ["phase": trial.phase, "human": human, "type": type.rawValue, "point": xy(point)])
        event.post(tap: human ? .cghidEventTap : .cgSessionEventTap)
    }

    func reset(_ phase: String) {
        trial.trigger = ""
        trial.human = home
        trial.phase = phase
        CGWarpMouseCursorPosition(home)
        pump(0.1)
        log("phase", ["phase": phase, "global": xy(cursor())])
    }
    if args[10] != "none" {
        reset("capture-present")
        post(.mouseMoved, at: home, human: true)
        pump(0.25)
        log("phase", ["phase": "capture-away"])
        CGWarpMouseCursorPosition(trial.ai)
        pump(0.25)
        reset("capture-returned")
        post(.mouseMoved, at: home, human: true)
        pump(0.22)
    }
    if args[10] == "omits" { return 0 }
    for trigger in ["session", "annotated", "monitor", "reconfigure", "display-link", "poll-8ms"] {
        for kind in ["warp", "post"] {
            reset("\(trigger)-\(kind)")
            trial.observations.removeAll()
            trial.trigger = trigger
            trial.started = now()
            log("stimulus", ["phase": trial.phase, "kindOfInput": kind, "start": trial.started])
            if kind == "warp" { CGWarpMouseCursorPosition(trial.ai) }
            else { post(.mouseMoved, at: trial.ai, human: false) }
            pump(0.14)
            log("trigger-result", ["phase": trial.phase, "samples": trial.observations, "after": xy(cursor())])
        }
    }
    let drag = CGPoint(x: home.x + 110, y: home.y + 12)
    for phase in ["baseline", "priority-explicit", "priority-reread"] {
        reset(phase)
        trial.priority = phase != "baseline"
        trial.relay = trial.priority
        trial.trigger = trial.priority ? "display-link" : ""
        func step(_ type: CGEventType, _ point: CGPoint, delta: CGPoint = .zero) {
            post(type, at: point, human: true, delta: delta)
            pump(0.095)
        }
        step(.mouseMoved, home)
        step(.leftMouseDown, home)
        step(.leftMouseUp, home)
        step(.leftMouseDown, home)
        if trial.priority {
            trial.started = now()
            CGWarpMouseCursorPosition(trial.ai)
            log("flow-warp", ["phase": phase, "requested": xy(trial.ai), "sample": xy(cursor()), "start": trial.started])
            pump(0.06)
            let at = phase == "priority-explicit" ? trial.ai : cursor()
            post(.leftMouseDown, at: at, human: false)
            pump(0.035)
            post(.leftMouseUp, at: at, human: false)
            pump(0.22)
        } else { pump(0.315) }
        step(.leftMouseDragged, drag, delta: CGPoint(x: 110, y: 12))
        step(.leftMouseUp, drag)
        step(.scrollWheel, drag)
        pump(0.3)
        log("stroke-result", ["phase": phase, "cursor": xy(cursor()), "human": xy(trial.human)])
    }
    reset("hid-human-control")
    trial.priority = true
    post(.mouseMoved, at: home, human: true)
    pump(0.09)
    trial.started = now()
    CGWarpMouseCursorPosition(trial.ai)
    post(.mouseMoved, at: trial.ai, human: true)
    pump(0.14)
    log("stroke-result", ["phase": trial.phase, "cursor": xy(cursor()), "human": xy(trial.human)])
    let deadline = Date(timeIntervalSinceNow: 1)
    while trial.children.contains(where: { $0.isRunning }) && Date() < deadline { pump(0.05) }
    for child in trial.children where child.isRunning { child.terminate(); return 6 }
    log("done", ["relayExits": trial.children.map(\.terminationStatus), "tapDisabled": trial.disabled])
    return trial.disabled || trial.children.map(\.terminationStatus) != [0] ? 6 : 0
}

exit(main())

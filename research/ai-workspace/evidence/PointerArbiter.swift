import AppKit
import ScreenCaptureKit

private let types: [CGEventType] = [.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp, .scrollWheel]
private let tapStages: [(String, CGEventTapLocation)] = [
    ("hid", .cghidEventTap), ("session", .cgSessionEventTap), ("annotated", .cgAnnotatedSessionEventTap)
]
private let human: Int64 = 11
private let ai: Int64 = 22
private let relay: Int64 = 33
private let radix: Int64 = 100000
private func ns() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }
private func pointer() -> CGPoint { CGEvent(source: nil)!.location }
private func xy(_ p: CGPoint) -> [CGFloat] { [p.x, p.y] }
private func mouseQuery() -> CGPoint {
    let p = NSEvent.mouseLocation
    return CGPoint(x: p.x, y: CGDisplayBounds(CGMainDisplayID()).height - p.y)
}
private struct CursorQueries {
    typealias Main = @convention(c) () -> UInt32
    typealias Read = @convention(c) (UInt32, UnsafeMutablePointer<CGPoint>) -> Int32
    let connection: UInt32
    let read: Read?

    init() {
        let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
        connection = dlsym(sky, "SLSMainConnectionID").map { unsafeBitCast($0, to: Main.self)() } ?? 0
        read = dlsym(sky, "SLSGetCurrentCursorLocation").map { unsafeBitCast($0, to: Read.self) }
    }

    func sample(_ cg: CGPoint) -> [String: Any] {
        var sample: [String: Any] = ["connection": connection, "cg": xy(cg), "nsEvent": xy(mouseQuery())]
        if let read {
            var own = CGPoint.zero
            var zero = CGPoint.zero
            if read(connection, &own) == 0 { sample["slsOwn"] = xy(own) }
            if read(0, &zero) == 0 { sample["slsZero"] = xy(zero) }
        }
        return sample
    }
}
private func row(_ kind: String, _ fields: [String: Any] = [:]) {
    let bytes = try! JSONSerialization.data(withJSONObject: fields.merging(["kind": kind, "t": ns()]) { $1 },
                                            options: [.sortedKeys])
    print(String(decoding: bytes, as: UTF8.self))
    fflush(stdout)
}

private func sender(_ actor: String, _ mode: String, _ origin: CGPoint) {
    guard readLine() != nil else { return }
    guard let source = CGEventSource(stateID: actor == "human" ? .hidSystemState : .privateState) else { exit(2) }
    let queries = CursorQueries()
    let base = origin + CGPoint(x: 145, y: 160)
    let count = actor == "human" ? 20 : 8
    for stroke in 0..<count {
        var anchor = base
        for (index, type) in types.enumerated() {
            if actor == "ai", index == 0 {
                let before = ns()
                let result = CGWarpMouseCursorPosition(base)
                row("warp", queries.sample(pointer()).merging(["stroke": stroke, "started": before,
                                                             "status": result.rawValue]) { $1 })
                Thread.sleep(forTimeInterval: 0.018)
                let read = pointer()
                row("read", queries.sample(read).merging(["stroke": stroke]) { $1 })
                if mode == "reread" { anchor = read }
            }
            let p = anchor + CGPoint(x: index >= 2 ? 24 : 0, y: 0)
            let tag = (actor == "human" ? human : ai) * radix + Int64(stroke * 10 + index)
            let event = type == .scrollWheel
                ? CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 1, wheel1: -24, wheel2: 0, wheel3: 0)
                : CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: p, mouseButton: .left)
            guard let event else { exit(4) }
            event.location = p
            event.setIntegerValueField(.eventSourceUserData, value: tag)
            row("send", ["id": tag, "at": xy(p), "type": type.rawValue])
            event.post(tap: .cghidEventTap)
            Thread.sleep(forTimeInterval: actor == "human" ? 0.022 : 0.035)
        }
    }
}

private func + (p: CGPoint, q: CGPoint) -> CGPoint { CGPoint(x: p.x + q.x, y: p.y + q.y) }

private func releaseSyntheticLeftButton() {
    guard NSEvent.pressedMouseButtons == 1 else { return }
    CGEvent(mouseEventSource: CGEventSource(stateID: .privateState), mouseType: .leftMouseUp,
            mouseCursorPosition: pointer(), mouseButton: .left)?.post(tap: .cghidEventTap)
}

private func windowFrame(_ pid: pid_t, _ wid: UInt32) -> CGRect? {
    guard let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, wid) as? [[String: Any]],
          let window = windows.first(where: { $0[kCGWindowNumber as String] as? UInt32 == wid
                                          && $0[kCGWindowOwnerPID as String] as? pid_t == pid }),
          let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
          let x = bounds["X"], let y = bounds["Y"], let w = bounds["Width"], let h = bounds["Height"]
    else { return nil }
    return CGRect(x: x, y: y, width: w, height: h)
}

private func waitForWindow(_ pid: pid_t, _ wid: UInt32) async throws -> CGRect? {
    for _ in 0..<20 {
        if let frame = windowFrame(pid, wid) { return frame }
        try await Task.sleep(for: .milliseconds(50))
    }
    return nil
}

@MainActor private final class Arbiter {
    typealias Post = @convention(c) (pid_t, CGEvent) -> Void
    typealias Locate = @convention(c) (CGEvent, Double, Double) -> Void
    typealias Stamp = @convention(c) (CGEvent, UInt32, Int64) -> Void
    let client: pid_t
    let humanPID: pid_t
    let proxy: pid_t
    let wid: Int64
    let target: CGRect
    let filtering: Bool
    let publicPost: Bool
    let mode: String
    let inputFD: Int32?
    let stock: Bool
    let filterStage: String
    let post: Post?
    let locate: Locate?
    let stamp: Stamp?
    let canvas: CGRect
    let queries = CursorQueries()
    var humanPosition: CGPoint
    var aiPosition: CGPoint?
    var held = false
    var disabled = false
    var lastSample: CGPoint?
    var stockSequence: Int64 = 0

    init(client: pid_t, humanPID: pid_t, proxy: pid_t, wid: Int64, target: CGRect, mode: String, inputFD: Int32?) {
        self.client = client
        self.humanPID = humanPID
        self.proxy = proxy
        self.wid = wid
        self.target = target
        canvas = CGRect(x: target.minX, y: target.maxY - 156, width: 280, height: 156)
        stock = mode.hasPrefix("stock-")
        filterStage = mode.hasPrefix("stock-filter-") ? String(mode.dropFirst("stock-filter-".count)) : "hid"
        filtering = mode.hasPrefix("filter") || mode.hasPrefix("stock-filter-")
        publicPost = mode == "filter-public"
        self.mode = mode
        self.inputFD = inputFD
        humanPosition = pointer()
        let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
        post = dlsym(sky, "SLEventPostToPid").map { unsafeBitCast($0, to: Post.self) }
        locate = dlsym(sky, "CGEventSetWindowLocation").map { unsafeBitCast($0, to: Locate.self) }
        stamp = dlsym(sky, "SLEventSetIntegerValueField").map { unsafeBitCast($0, to: Stamp.self) }
    }

    func sample() {
        let p = pointer()
        if lastSample != p {
            if stock, lastSample.map({ target.contains($0) }) != target.contains(p) {
                row("proxy-crossing", ["inside": target.contains(p)])
            }
            lastSample = p
            if !stock { row("observer-read", queries.sample(p)) }
        }
        if !stock, filtering, !disabled, target.contains(p) { restore("poll", from: p) }
    }

    func restore(_ route: String, from p: CGPoint) {
        guard p != humanPosition else { return }
        let start = ns()
        let status = CGWarpMouseCursorPosition(humanPosition)
        let end = ns()
        row("restore", ["route": route, "from": xy(p), "after": xy(pointer()), "want": xy(humanPosition),
                        "started": start, "callNs": end - start, "status": status.rawValue])
    }

    func receive(_ stage: String, _ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let passthrough = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            disabled = true
            held = false
            row("tap-disabled", ["stage": stage])
            return passthrough
        }
        let id = event.getIntegerValueField(.eventSourceUserData)
        let pid = event.getIntegerValueField(.eventSourceUnixProcessID)
        let isAI = pid == Int64(client) && (stock || id / radix == ai)
        let isHuman = stock ? !isAI : id / radix == human && pid == Int64(humanPID)
        let physical = CGDisplayBounds(CGMainDisplayID())
        if stage == "hid", isHuman, physical.contains(event.location), physical.contains(pointer()) {
            humanPosition = event.location
        }
        guard isAI || (!stock && isHuman) else { return passthrough }
        let arrived = ns()
        let p = pointer()
        let inside = target.contains(event.location)
        let shouldFilter = stage == filterStage && isAI && filtering && !disabled
            && (!stock || canvas.contains(event.location))
        if shouldFilter, !stock || target.contains(p) { restore(stage, from: p) }
        if !stock || !filtering || inside || target.contains(p) {
            row("tap", ["stage": stage, "id": id, "source": pid, "at": xy(event.location), "global": xy(p),
                        "arrived": arrived, "window": event.getIntegerValueField(.mouseEventWindowUnderMousePointer),
                        "handler": event.getIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent),
                        "eventTime": event.timestamp, "type": type.rawValue,
                        "sourceState": event.getIntegerValueField(.eventSourceStateID), "drop": shouldFilter])
        }
        guard shouldFilter else { return passthrough }
        let sequence: Int64
        if stock {
            stockSequence += 1
            sequence = stockSequence
        } else { sequence = id % radix }
        let local = event.location - target.origin
        let source = CGEventSource(stateID: .privateState)
        source?.userData = relay * radix + sequence
        let fresh = type == .scrollWheel
            ? CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 1,
                      wheel1: Int32(clamping: event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)), wheel2: 0, wheel3: 0)
            : CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: event.location, mouseButton: .left)
        if target.contains(event.location), let post, let locate, let stamp, let copy = fresh,
           !(type == .leftMouseDown && held),
           !([CGEventType.leftMouseDragged, .leftMouseUp].contains(type) && !held) {
            aiPosition = event.location
            if type == .leftMouseDown { held = true }
            if type == .leftMouseUp { held = false }
            copy.setIntegerValueField(.eventSourceUserData, value: relay * radix + sequence)
            copy.location = event.location
            copy.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: wid)
            copy.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: wid)
            let fields: [(UInt32, Int64)] = [(0, type == .mouseMoved ? 2 : 3), (1, 1), (3, 0), (7, 3),
                                            (40, Int64(proxy)), (51, wid), (58, 9001), (91, wid), (92, wid)]
            for (field, value) in fields { stamp(copy, field, value) }
            let native = mode == "filter-inverted" ? CGPoint(x: local.x, y: target.height - local.y) : local
            locate(copy, native.x, native.y)
            let heldAtIngress = held
            let relayKind = ["move", "down", "drag", "up", "scroll"][types.firstIndex(of: type)!]
            let delta = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
            DispatchQueue.main.async {
                if let fd = self.inputFD {
                    let msg = "\(self.wid) \(relay * radix + sequence) \(relayKind) \(local.x) \(self.target.height - local.y) \(heldAtIngress ? 1 : 0) \(delta)\n"
                    let size = msg.utf8.count
                    guard msg.withCString({ write(fd, $0, size) }) == size else {
                        row("relay-write-failed", ["id": id])
                        return
                    }
                } else if self.publicPost { copy.postToPid(self.proxy) }
                else { post(self.proxy, copy) }
                row("relay", ["id": id, "sequence": sequence, "at": xy(local), "held": heldAtIngress, "arrived": arrived])
            }
        } else {
            if type == .leftMouseUp { held = false }
            row("drop-unroutable", ["id": id, "at": xy(event.location), "held": held])
        }
        return nil
    }
}

private func - (p: CGPoint, q: CGPoint) -> CGPoint { CGPoint(x: p.x - q.x, y: p.y - q.y) }

private final class Context {
    let arbiter: Arbiter
    let name: String
    init(_ arbiter: Arbiter, _ name: String) { self.arbiter = arbiter; self.name = name }
}

@MainActor private final class RouteProbe {
    let stage: String
    var onEvent: ((String, CGEventType, CGEvent) -> Bool)?
    init(_ stage: String) { self.stage = stage }
}

@MainActor private func routeMatrix(_ pid: pid_t, _ wid: UInt32, _ origin: CGPoint, _ home: CGPoint) async throws {
    let buttons = NSEvent.pressedMouseButtons
    let frame = try await waitForWindow(pid, wid)
    guard CGPreflightListenEventAccess(), CGPreflightPostEventAccess(), buttons == 0,
          CGDisplayBounds(CGMainDisplayID()).contains(home),
          frame?.contains(origin + CGPoint(x: 145, y: 160)) == true else {
        row("route-setup-rejected", ["buttons": buttons, "frame": String(describing: frame)])
        exit(2)
    }
    let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    guard let post = dlsym(sky, "SLEventPostToPid").map({ unsafeBitCast($0, to: Arbiter.Post.self) }),
          let locate = dlsym(sky, "CGEventSetWindowLocation").map({ unsafeBitCast($0, to: Arbiter.Locate.self) }),
          let stamp = dlsym(sky, "SLEventSetIntegerValueField").map({ unsafeBitCast($0, to: Arbiter.Stamp.self) })
    else { exit(4) }
    let taps = tapStages.map { RouteProbe($0.0) }
    var ports: [CFMachPort] = []
    let original = pointer()
    defer {
        ports.forEach(CFMachPortInvalidate)
        withExtendedLifetime(taps) {}
        releaseSyntheticLeftButton()
        CGWarpMouseCursorPosition(original)
    }
    for (index, (_, location)) in tapStages.enumerated() {
        guard let port = CGEvent.tapCreate(tap: location, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: types.reduce(0) { $0 | (1 << $1.rawValue) },
            callback: { _, type, event, data in
                let probe = Unmanaged<RouteProbe>.fromOpaque(data!).takeUnretainedValue()
                return MainActor.assumeIsolated {
                    probe.onEvent?(probe.stage, type, event) == true ? nil : Unmanaged.passUnretained(event)
                }
            }, userInfo: Unmanaged.passUnretained(taps[index]).toOpaque()) else { exit(4) }
        ports.append(port)
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
    }
    let far = origin + CGPoint(x: 145, y: 160)
    guard !CGDisplayBounds(CGMainDisplayID()).contains(far) else { exit(3) }
    let capture = PhysicalCapture(CGRect(x: home.x - 35, y: home.y - 30, width: 120, height: 90))
    let stream = try await capture.start()
    CGWarpMouseCursorPosition(home)
    try await Task.sleep(for: .milliseconds(260))
    let physicalHash = capture.latest
    CGWarpMouseCursorPosition(far)
    try await Task.sleep(for: .milliseconds(260))
    let virtualHash = capture.latest
    var trial = 0
    for (route, tapLocation) in tapStages.map({ ($0.0, Optional($0.1)) }) + [("pid", nil), ("warp", nil)] {
        for drop in route == "warp" ? ["none", "all"] : ["none", "hid", "session", "annotated"] {
            for click in route == "warp" ? [false] : [false, true] {
                trial += 1
                CGWarpMouseCursorPosition(home)
                try await Task.sleep(for: .milliseconds(45))
                let start = pointer()
                guard start == home else { exit(5) }
                let base = relay * radix + Int64(trial * 10)
                var observed: [[String: Any]] = []
                var points: [CGPoint] = []
                var appKitPoints: [CGPoint] = []
                let frameStart = capture.hashes.count
                let started = ns()
                var disableCount = 0
                for tap in taps {
                    tap.onEvent = { stage, type, event in
                        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { disableCount += 1 }
                        let id = event.getIntegerValueField(.eventSourceUserData)
                        guard route == "warp" ? event.location == far : (base...base + 2).contains(id)
                        else { return false }
                        let p = pointer()
                        let stop = drop == stage || drop == "all"
                        observed.append(["stage": stage, "type": type.rawValue, "drop": stop, "cg": xy(p)])
                        points.append(p)
                        appKitPoints.append(mouseQuery())
                        return stop
                    }
                }
                var warpStatus: Int32 = 0
                if route == "warp" {
                    warpStatus = CGWarpMouseCursorPosition(far).rawValue
                }
                let operations: [CGEventType] = route == "warp" ? [] : click ? [.leftMouseDown, .leftMouseUp] : [.mouseMoved]
                var firstMoveNs: UInt64?
                func sample() {
                    let p = pointer()
                    points.append(p)
                    appKitPoints.append(mouseQuery())
                    if p != start && firstMoveNs == nil { firstMoveNs = ns() - started }
                }
                for (n, type) in operations.enumerated() {
                    let source = CGEventSource(stateID: .privateState)
                    source?.userData = base + Int64(n)
                    guard let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: far,
                                          mouseButton: .left) else { exit(4) }
                    if let tapLocation { e.post(tap: tapLocation) }
                    else {
                        let local = far - origin
                        e.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(wid))
                        e.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(wid))
                        let fields: [(UInt32, Int64)] = [(0, type == .leftMouseDown ? 2 : 3), (1, 1), (3, 0), (7, 3),
                                                        (40, Int64(pid)), (51, Int64(wid)), (58, Int64(trial)),
                                                        (91, Int64(wid)), (92, Int64(wid))]
                        for (field, value) in fields { stamp(e, field, value) }
                        locate(e, local.x, local.y)
                        post(pid, e)
                    }
                    for _ in 0..<12 {
                        sample()
                        try await Task.sleep(for: .milliseconds(2))
                    }
                }
                for _ in 0..<24 {
                    sample()
                    try await Task.sleep(for: .milliseconds(2))
                }
                let hashes = capture.hashes.dropFirst(frameStart)
                let calibrated = physicalHash != nil && virtualHash != nil && physicalHash != virtualHash
                row("route-result", ["route": route, "dropAt": drop, "test": click ? "click" : "move", "base": base,
                                     "start": xy(start), "target": xy(far), "samples": points.count,
                                     "maxDistance": points.map { hypot($0.x - start.x, $0.y - start.y) }.max() ?? 0,
                                     "nsEventMoved": appKitPoints.contains { $0 != start },
                                     "firstPolledMoveNs": firstMoveNs as Any? ?? NSNull(),
                                     "physicalFrames": hashes.count, "captureCalibrated": calibrated,
                                     "physicalAbsentFrames": calibrated ? hashes.filter { $0 == virtualHash }.count : -1,
                                     "tap": observed, "warpStatus": warpStatus, "tapDisabled": disableCount])
            }
        }
    }
    try await stream.stopCapture()
}

private final class PhysicalCapture: NSObject, SCStreamOutput {
    let crop: CGRect
    var hashes: [UInt64] = []
    var latest: UInt64? { hashes.last }
    init(_ crop: CGRect) { self.crop = crop }
    func start() async throws -> SCStream {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let config = SCStreamConfiguration()
        config.sourceRect = crop
        config.width = Int(crop.width)
        config.height = Int(crop.height)
        config.showsCursor = true
        config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        config.pixelFormat = kCVPixelFormatType_32BGRA
        let stream = SCStream(filter: SCContentFilter(display: display, excludingWindows: []),
                              configuration: config, delegate: nil)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: .main)
        try await stream.startCapture()
        return stream
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let buffer = sample.imageBuffer,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                          as? [[SCStreamFrameInfo: Any]])?.first,
              info[.status] as? Int == SCFrameStatus.complete.rawValue,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        var hash: UInt64 = 14695981039346656037
        for y in 0..<CVPixelBufferGetHeight(buffer) {
            for x in 0..<(CVPixelBufferGetWidth(buffer) * 4) {
                hash = (hash ^ UInt64(base[y * stride + x])) &* 1099511628211
            }
        }
        hashes.append(hash)
        row("frame", ["hash": String(hash), "presentation": sample.presentationTimeStamp.seconds, "cg": xy(pointer())])
    }
}

@main private struct Probe {
    @MainActor static func main() async throws {
        let args = Array(CommandLine.arguments.dropFirst())
        _ = NSApplication.shared
        if args.first == "send", args.count == 5, let x = Double(args[3]), let y = Double(args[4]) {
            sender(args[1], args[2], CGPoint(x: x, y: y))
            return
        }
        if args.first == "route-matrix", args.count == 7, let pid = Int32(args[1]), let wid = UInt32(args[2]),
           let x = Double(args[3]), let y = Double(args[4]), let hx = Double(args[5]), let hy = Double(args[6]) {
            try await routeMatrix(pid, wid, CGPoint(x: x, y: y), CGPoint(x: hx, y: hy))
            return
        }
        guard (9...10).contains(args.count), let client = Int32(args[1]), client > 0, let humanPID = Int32(args[2]),
              let proxy = Int32(args[3]), let wid = Int64(args[4]),
              let windowID = UInt32(exactly: wid),
              let x = Double(args[5]), let y = Double(args[6]), let hx = Double(args[7]), let hy = Double(args[8]),
              CGPreflightListenEventAccess(),
              args[0] == "stock-observe" || (CGPreflightPostEventAccess() && NSEvent.pressedMouseButtons == 0)
        else { exit(2) }
        let stock = args[0].hasPrefix("stock-")
        let fd = args.count == 10 ? Int32(args[9]) : nil
        if stock, args[0] != "stock-observe" {
            guard fd != nil, ["stock-filter-hid", "stock-filter-session", "stock-filter-annotated"].contains(args[0])
            else { exit(2) }
        }
        let target = CGRect(x: x, y: y, width: 400, height: 270)
        let physical = CGDisplayBounds(CGMainDisplayID())
        let original = pointer()
        let frame = stock ? try await waitForWindow(proxy, windowID) : windowFrame(proxy, windowID)
        guard !physical.intersects(target), physical.contains(original),
              !stock || frame?.contains(CGPoint(x: target.midX, y: target.midY)) == true else {
            row("geometry-rejected", ["target": String(describing: target), "frame": String(describing: frame),
                                      "cursor": xy(original), "physical": String(describing: physical)])
            exit(3)
        }
        let capture = PhysicalCapture(CGRect(x: hx + 110, y: hy + 130, width: 120, height: 90))
        var stream: SCStream?
        if !stock {
            do { stream = try await capture.start() }
            catch { row("capture-error", ["error": String(describing: error)]) }
        }
        let home = CGPoint(x: hx + 145, y: hy + 160)
        if stream != nil {
            for (name, p) in [("physical", home), ("virtual", target.origin + CGPoint(x: 145, y: 160))] {
                CGWarpMouseCursorPosition(p)
                row("calibrate", ["state": name])
                try await Task.sleep(for: .milliseconds(240))
            }
        }
        let arbiter = Arbiter(client: client, humanPID: humanPID, proxy: proxy, wid: wid, target: target,
                              mode: args[0], inputFD: fd)
        let stages = stock ? tapStages : tapStages.filter { $0.0 != "session" }
        let contexts = stages.map { Context(arbiter, $0.0) }
        var ports: [CFMachPort] = []
        for (index, stage) in stages.enumerated() {
            let (name, location) = stage
            guard let port = CGEvent.tapCreate(tap: location, place: .headInsertEventTap,
                options: name == arbiter.filterStage && arbiter.filtering ? .defaultTap : .listenOnly,
                eventsOfInterest: types.reduce(0) { $0 | (1 << $1.rawValue) },
                callback: { _, type, event, data in
                    let context = Unmanaged<Context>.fromOpaque(data!).takeUnretainedValue()
                    return MainActor.assumeIsolated { context.arbiter.receive(context.name, type, event) }
                }, userInfo: Unmanaged.passUnretained(contexts[index]).toOpaque()) else { exit(4) }
            ports.append(port)
            CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
        }
        if !stock {
            CGWarpMouseCursorPosition(home)
            arbiter.humanPosition = home
        }
        let timer = Timer(timeInterval: 0.002, repeats: true) { _ in
            MainActor.assumeIsolated { arbiter.sample() }
        }
        RunLoop.main.add(timer, forMode: .common)
        row("ready", ["capture": stream != nil, "filtering": arbiter.filtering, "stage": arbiter.filterStage,
                      "frame": String(describing: frame)])
        try await Task.sleep(for: .seconds(stock ? 30 : 3.3))
        timer.invalidate()
        ports.forEach(CFMachPortInvalidate)
        withExtendedLifetime(contexts) {}
        if let stream { try? await stream.stopCapture() }
        withExtendedLifetime(capture) {}
        if !stock {
            releaseSyntheticLeftButton()
            CGWarpMouseCursorPosition(original)
        }
    }
}

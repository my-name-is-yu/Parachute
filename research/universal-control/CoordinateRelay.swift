import AppKit
import CoreImage
import ImageIO
@preconcurrency import ScreenCaptureKit

func relayLog(_ event: String, _ fields: [String: Any] = [:]) {
    var row = fields
    row["event"] = event
    row["time"] = ProcessInfo.processInfo.systemUptime
    if let bytes = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) {
        FileHandle.standardOutput.write(bytes + Data([10]))
    }
}

struct RelayInput: Decodable {
    let phase: String
    let x: Double
    let y: Double

    var point: CGPoint { CGPoint(x: x, y: y) }
}

@MainActor
private final class RelaySender {
    let target: Target
    let bounds: CGRect
    let front: NSRunningApplication
    let receiver: NSRunningApplication
    let source: CGEventSource
    let post: ControlSkyPost
    let set: ControlSkyInteger
    let locate: ControlSkyLocation
    let tabletPoint: Bool
    let tabletTrial: Bool?
    private var proximityEntered = false
    private var primed = false
    private var held: CGPoint?
    private var previous: CGPoint?

    init?(target: Target, tabletPoint: Bool, tabletTrial: Bool?) {
        guard let front = NSWorkspace.shared.frontmostApplication, let receiver = NSRunningApplication(processIdentifier: target.pid),
              front.processIdentifier != target.pid, front.processIdentifier != getpid(), !receiver.isActive,
              CGPreflightPostEventAccess(), let bounds = windowBounds(target), !bounds.isEmpty,
              let source = CGEventSource(stateID: .privateState),
              let post = controlSky("SLEventPostToPid", ControlSkyPost.self),
              let set = controlSky("SLEventSetIntegerValueField", ControlSkyInteger.self),
              let locate = controlSky("CGEventSetWindowLocation", ControlSkyLocation.self) else { return nil }
        self.target = target
        self.bounds = bounds
        self.front = front
        self.receiver = receiver
        self.source = source
        self.post = post
        self.set = set
        self.locate = locate
        self.tabletPoint = tabletPoint
        self.tabletTrial = tabletTrial
    }

    private func identity() -> Bool { !receiver.isTerminated && windowBounds(target) == bounds }

    private func safe() -> Bool {
        identity() && !front.isTerminated && !receiver.isActive &&
            NSWorkspace.shared.frontmostApplication?.processIdentifier == front.processIdentifier
    }

    func prime(_ mode: String) async -> Bool {
        let records: [(UInt8, UInt8, UInt64)] = [(0x0D, 1, 120), (1, 0, 50)]
        for (kind, subtype, delay) in records.prefix(mode == "none" ? 0 : mode == "focus" ? 1 : 2) {
            guard safe(), controlFocus(target.pid, window: target.windowID, kind: kind, subtype: subtype) else { return false }
            relayLog("relay-prime", ["kind": kind])
            try? await Task.sleep(nanoseconds: delay * 1_000_000)
        }
        primed = safe()
        return primed
    }

    func input(_ phase: String, at point: CGPoint) {
        guard primed, safe() else {
            end()
            relayLog("relay-refused", ["phase": phase, "reason": "identity or foreground changed"])
            return
        }
        if tabletTrial != nil, held == nil, phase == "tablet-enter" || phase == "tablet-leave" {
            let entering = phase == "tablet-enter"
            if !entering || tabletTrial == true { proximity(entering, at: point) }
            previous = point
            return
        }
        let kind: CGEventType
        switch (phase, held) {
        case ("hover", nil): kind = .mouseMoved
        case ("down", nil): kind = .leftMouseDown
        case ("move", .some): kind = .leftMouseDragged
        case ("up", .some): kind = .leftMouseUp
        default:
            relayLog("relay-refused", ["phase": phase, "reason": "unexpected phase"])
            return
        }
        if send(kind, point) {
            if kind == .leftMouseUp { held = nil }
            else if kind != .mouseMoved { held = point }
        }
    }

    func end() {
        if let held, identity() { _ = send(.leftMouseUp, held) }
        held = nil
        if proximityEntered, identity(), let previous { proximity(false, at: previous) }
        primed = false
    }

    private func proximity(_ entering: Bool, at point: CGPoint) {
        let global = CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y)
        guard let event = CGEvent(mouseEventSource: source, mouseType: .mouseMoved,
                                  mouseCursorPosition: global, mouseButton: .left)
        else { relayLog("relay-refused", ["reason": "proximity event unavailable"]); return }
        event.type = .tabletProximity
        event.setIntegerValueField(.tabletProximityEventDeviceID, value: 0xe6a1)
        event.setIntegerValueField(.tabletProximityEventVendorPointerType, value: 2)
        event.setIntegerValueField(.tabletProximityEventVendorUniqueID, value: 0x504352540001)
        event.setIntegerValueField(.tabletProximityEventPointerType, value: 1)
        event.setIntegerValueField(.tabletProximityEventEnterProximity, value: entering ? 1 : 0)
        let raw = Unmanaged.passUnretained(event).toOpaque()
        locate(raw, point.x, point.y)
        set(raw, 40, Int64(target.pid))
        for field: UInt32 in [51, 52, 91, 92] { set(raw, field, Int64(target.windowID)) }
        post(target.pid, raw)
        proximityEntered = entering
        relayLog("relay-proximity-post", ["enter": entering, "id": 0xe6a1])
    }

    private func send(_ kind: CGEventType, _ point: CGPoint) -> Bool {
        let global = CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y)
        guard let event = CGEvent(mouseEventSource: source, mouseType: kind, mouseCursorPosition: global,
                                  mouseButton: .left) else { return false }
        let old = previous ?? point
        event.flags = []
        event.setIntegerValueField(.mouseEventClickState, value: 1)
        event.setIntegerValueField(.mouseEventNumber, value: 17)
        let pressure: Double = kind == .leftMouseDown || kind == .leftMouseDragged ? (tabletTrial == nil ? 1 : 0.5) : 0
        event.setDoubleValueField(.mouseEventPressure, value: pressure)
        let subtype: Int64 = tabletPoint && (tabletTrial == nil || kind != .mouseMoved) ? 1 : 0
        if tabletTrial != nil, subtype == 1 {
            set(Unmanaged.passUnretained(event).toOpaque(), 7, subtype)
            event.setIntegerValueField(.tabletEventDeviceID, value: 0xe6a1)
            event.setDoubleValueField(.tabletEventPointPressure, value: pressure)
        }
        let delta = CGPoint(x: point.x.rounded() - old.x.rounded(), y: point.y.rounded() - old.y.rounded())
        let cursor = CGEvent(source: nil)?.location
        let shared = CGEventSource.buttonState(.combinedSessionState, button: .left)
        let top = cursor.flatMap { point in
            (CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]])?.first { row in
                guard let layer = row[kCGWindowLayer as String] as? Int,
                      layer == 0 || layer == Int(NSWindow.Level.floating.rawValue),
                      let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                      let rect = CGRect(dictionaryRepresentation: bounds) else { return false }
                return rect.contains(point)
            }
        }
        let overB = top?[kCGWindowNumber as String] as? CGWindowID == target.windowID
        controlCoordinate(event, pid: target.pid, window: target.windowID, location: point, delta: delta,
                          post: post, set: set, setLocation: locate, mouseSubtype: subtype)
        previous = point
        relayLog("relay-post", ["kind": kind.rawValue, "x": point.x, "y": point.y,
                                "sharedLeft": shared, "cursorX": cursor?.x ?? -1, "cursorY": cursor?.y ?? -1,
                                "pointerOverB": overB])
        return true
    }
}

@MainActor
private final class RelayPanel: NSPanel {
    var captureTimer: Timer?
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
private final class RelaySurface: NSView {
    let sender: RelaySender
    var image: CGImage? { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }

    init(frame: NSRect, sender: RelaySender) {
        self.sender = sender
        super.init(frame: frame)
    }
    required init?(coder: NSCoder) { nil }

    override func draw(_ rect: NSRect) {
        NSColor.black.setFill()
        rect.fill()
        if let image {
            NSImage(cgImage: image, size: bounds.size).draw(in: bounds, from: .zero,
                                                            operation: .sourceOver, fraction: 1, respectFlipped: true,
                                                            hints: nil)
        }
    }

    func accept(_ phase: String, at point: CGPoint) {
        guard image != nil, bounds.contains(point) else {
            if phase == "up" { sender.end() }
            relayLog("surface-refused", ["phase": phase, "reason": "outside the visible proxy frame"])
            return
        }
        let x = sender.bounds.width * point.x / bounds.width
        let y = sender.bounds.height * point.y / bounds.height
        relayLog("surface-input", ["phase": phase, "x": point.x, "y": point.y])
        sender.input(phase, at: CGPoint(x: x, y: y))
    }

    override func mouseMoved(with event: NSEvent) { accept("hover", at: convert(event.locationInWindow, from: nil)) }
    override func mouseDown(with event: NSEvent) { accept("down", at: convert(event.locationInWindow, from: nil)) }
    override func mouseDragged(with event: NSEvent) { accept("move", at: convert(event.locationInWindow, from: nil)) }
    override func mouseUp(with event: NSEvent) { accept("up", at: convert(event.locationInWindow, from: nil)) }
}

private final class RelayFrames: NSObject, SCStreamOutput, SCStreamDelegate {
    private let context = CIContext()
    private let output: URL
    private let update: @MainActor @Sendable (CGImage) -> Void
    private var sequence = 0
    private var last = -1.0
    private var lastStatus: Int?

    init(output: URL, update: @escaping @MainActor @Sendable (CGImage) -> Void) {
        self.output = output
        self.update = update
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        let received = ProcessInfo.processInfo.systemUptime
        guard type == .screen else { return }
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
            as? [[SCStreamFrameInfo: Any]]
        let status = attachments?.first?[.status] as? Int ?? -1
        if status != lastStatus || status == SCFrameStatus.complete.rawValue {
            relayLog("relay-sample", ["status": status, "received": received,
                                      "hasImage": sample.imageBuffer != nil])
        }
        lastStatus = status
        guard status == SCFrameStatus.complete.rawValue, let buffer = sample.imageBuffer else { return }
        let source = CIImage(cvImageBuffer: buffer)
        guard let image = context.createCGImage(source, from: source.extent) else { return }
        let update = self.update
        DispatchQueue.main.async { update(image) }
        guard received - last >= 0.055, sequence < 200 else { return }
        last = received
        sequence += 1
        let name = String(format: "frame-%04d.png", sequence)
        guard let destination = CGImageDestinationCreateWithURL(output.appendingPathComponent(name) as CFURL,
                                                               "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, image, nil)
        if CGImageDestinationFinalize(destination) { relayLog("relay-frame", ["file": name, "received": received]) }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        relayLog("relay-stream-error", ["reason": String(describing: error)])
    }
}

@MainActor
private func legacyCapture(_ wid: CGWindowID, output: URL,
                           update: @escaping @MainActor @Sendable (CGImage) -> Void) -> Timer? {
    typealias Capture = @convention(c) (CGRect, UInt32, CGWindowID, UInt32) -> Unmanaged<CGImage>?
    guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else {
        relayLog("legacy-unavailable")
        return nil
    }
    let capture = unsafeBitCast(symbol, to: Capture.self)
    return Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { _ in
        let received = ProcessInfo.processInfo.systemUptime
        guard let image = capture(.null, CGWindowListOption.optionIncludingWindow.rawValue, wid,
                                  CGWindowImageOption.boundsIgnoreFraming.rawValue)?.takeRetainedValue() else {
            relayLog("legacy-empty", ["received": received])
            return
        }
        MainActor.assumeIsolated { update(image) }
        let name = String(format: "legacy-%.6f.png", received)
        guard let destination = CGImageDestinationCreateWithURL(output.appendingPathComponent(name) as CFURL,
                                                               "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, image, nil)
        if CGImageDestinationFinalize(destination) {
            relayLog("legacy-frame", ["file": name, "received": received, "width": image.width, "height": image.height])
        }
    }
}

@main
struct CoordinateRelay {
    @MainActor
    static func run(_ args: [String]) async {
        let flags = Set(args.dropFirst(3))
        let rates = flags.filter { $0.hasPrefix("--fps=") }
        let modes = flags.filter { $0.hasPrefix("--prime=") }
        let tablets = flags.intersection(["--tablet-trial=enter", "--tablet-trial=no-enter"])
        let tabletTrial = tablets.first.map { $0 == "--tablet-trial=enter" }
        let rate = rates.first.flatMap { Int32($0.dropFirst(6)) } ?? 15
        let mode = modes.first.map { String($0.dropFirst(8)) } ?? "both"
        guard args.count >= 3, rates.count <= 1, modes.count <= 1, tablets.count <= 1, [1, 15, 60].contains(rate),
              ["none", "focus", "both"].contains(mode),
              flags.subtracting(rates).subtracting(modes).subtracting(tablets).isSubset(of: ["--tablet-point", "--legacy-capture", "--legacy-preview"]),
              let pid = pid_t(args[0]), let wid = CGWindowID(args[1]),
              CGPreflightScreenCaptureAccess(),
              let sender = RelaySender(target: Target(pid: pid, windowID: wid),
                                       tabletPoint: flags.contains("--tablet-point") || tabletTrial != nil, tabletTrial: tabletTrial),
              tabletTrial == nil || !sender.bounds.intersects(CGDisplayBounds(CGMainDisplayID())),
              let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false),
              let window = content.windows.first(where: { $0.windowID == wid && $0.owningApplication?.processID == pid })
        else { relayLog("relay-refused", ["reason": "target, foreground, or capture unavailable"]); exit(1) }
        let size = CGSize(width: 480, height: 480 * sender.bounds.height / sender.bounds.width)
        let origin = NSPoint(x: (NSScreen.main?.visibleFrame.maxX ?? 1000) - size.width - 10, y: 48)
        let panel = RelayPanel(contentRect: NSRect(origin: origin, size: size), styleMask: [.titled, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.title = "Coordinate video relay"
        panel.level = .floating
        panel.acceptsMouseMovedEvents = true
        panel.hidesOnDeactivate = false
        let surface = RelaySurface(frame: NSRect(origin: .zero, size: size), sender: sender)
        panel.contentView = surface
        let config = SCStreamConfiguration()
        config.width = Int(sender.bounds.width)
        config.height = Int(sender.bounds.height)
        config.minimumFrameInterval = CMTime(value: 1, timescale: rate)
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        config.ignoreGlobalClipSingleWindow = true
        let output = URL(fileURLWithPath: args[2], isDirectory: true)
        let frames = RelayFrames(output: output) {
            if !flags.contains("--legacy-preview") || surface.image == nil { surface.image = $0 }
        }
        let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: window), configuration: config, delegate: frames)
        do {
            try stream.addStreamOutput(frames, type: .screen, sampleHandlerQueue: DispatchQueue(label: "relay-frames"))
            try await stream.startCapture()
        } catch {
            relayLog("relay-refused", ["reason": String(describing: error)])
            exit(1)
        }
        panel.orderFrontRegardless()
        guard await sender.prime(mode) else { relayLog("relay-refused", ["reason": "priming failed"]); exit(1) }
        if flags.contains("--legacy-capture") || flags.contains("--legacy-preview") {
            panel.captureTimer = legacyCapture(wid, output: output) {
                if flags.contains("--legacy-preview") { surface.image = $0 }
            }
        }
        relayLog("relay-ready", ["width": size.width, "height": size.height, "targetWidth": sender.bounds.width,
                                 "targetHeight": sender.bounds.height, "window": panel.windowNumber,
                                 "front": sender.front.processIdentifier, "fps": rate, "prime": mode,
                                 "physicalIntersection": sender.bounds.intersects(CGDisplayBounds(CGMainDisplayID())),
                                 "screens": NSScreen.screens.compactMap { screen -> [String: Any]? in
                                     guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return nil }
                                     let bounds = CGDisplayBounds(id)
                                     let overlap = bounds.intersection(sender.bounds)
                                     return ["id": id, "scale": screen.backingScaleFactor,
                                             "x": bounds.minX, "y": bounds.minY, "width": bounds.width, "height": bounds.height,
                                             "overlapWidth": overlap.isNull ? 0 : overlap.width,
                                             "overlapHeight": overlap.isNull ? 0 : overlap.height]
                                 }])
        DispatchQueue.global().async {
            while let line = readLine() {
                guard let input = try? JSONDecoder().decode(RelayInput.self, from: Data(line.utf8)) else { continue }
                DispatchQueue.main.sync { surface.accept(input.phase, at: input.point) }
            }
            DispatchQueue.main.async {
                sender.end()
                panel.captureTimer?.invalidate()
                panel.orderOut(nil)
                Task {
                    try? await stream.stopCapture()
                    NSApp.terminate(nil)
                }
            }
        }
    }

    @MainActor
    static func main() {
        let app = NSApplication.shared
        if ["--human", "--human-local"].contains(CommandLine.arguments.dropFirst().first ?? "") {
            runRelayHuman(Array(CommandLine.arguments.dropFirst(2)), local: CommandLine.arguments[1] == "--human-local")
            return
        }
        if CommandLine.arguments.dropFirst().first == "--occlusion-witness" {
            runOcclusionWitness(Array(CommandLine.arguments.dropFirst(2)))
            return
        }
        if CommandLine.arguments.dropFirst().first == "--place" {
            runRelayPlacement(Array(CommandLine.arguments.dropFirst(2)))
            return
        }
        app.setActivationPolicy(.accessory)
        Task { await run(Array(CommandLine.arguments.dropFirst())) }
        app.run()
    }
}

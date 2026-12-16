import AppKit
import ApplicationServices
import ImageIO
import ScreenCaptureKit

private func emit(_ data: [String: Any]) {
    let encoded = try! JSONSerialization.data(withJSONObject: data, options: [.sortedKeys])
    print(String(decoding: encoded, as: UTF8.self))
    fflush(stdout)
}

@MainActor private final class RescueTrace {
    let id: CGWindowID
    let target: CGPoint
    let window: AXUIElement
    var attempts = 0
    var lastFrame: CGRect?
    private let settlesOnSpace: Bool
    private var spaceStarted: UInt64?
    private var stableSince: UInt64 = 0
    private var spaceWrites = 0
    private var awaitingReadback = false

    init(_ id: CGWindowID, _ target: CGPoint, _ window: AXUIElement, settlesOnSpace: Bool) {
        self.id = id
        self.target = target
        self.window = window
        self.settlesOnSpace = settlesOnSpace
    }

    nonisolated func record(_ event: String, _ fields: [String: Any] = [:]) {
        var row = fields
        row["kind"] = event
        row["observedNs"] = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        emit(row)
    }

    func sample(_ event: String, repark: Bool) {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        if settlesOnSpace && event == "workspace-active-space" {
            spaceStarted = now
            stableSince = now
            spaceWrites = 0
            awaitingReadback = false
        }
        let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]]
        guard let raw = rows?.first?[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: raw) else {
            stableSince = now
            record(event, ["missing": true])
            if let started = spaceStarted, now - started >= 3_000_000_000 {
                spaceStarted = nil
                record("space-recovery-end", ["missing": true, "writes": spaceWrites])
            }
            return
        }
        if frame != lastFrame { stableSince = now }
        if event != "sample" || frame != lastFrame {
            record(event, ["frame": [frame.minX, frame.minY, frame.width, frame.height]])
        }
        lastFrame = frame
        if settlesOnSpace {
            if event == "sample", let started = spaceStarted {
                if now - started >= 3_000_000_000 {
                    spaceStarted = nil
                    record("space-recovery-end", ["parked": frame.origin == target, "writes": spaceWrites])
                } else if now - started >= 850_000_000, now - stableSince >= 300_000_000 {
                    if awaitingReadback {
                        awaitingReadback = false
                        record("space-repark-readback", ["parked": frame.origin == target, "attempt": spaceWrites])
                    }
                    if frame.origin != target, spaceWrites < 2 {
                        spaceWrites += 1
                        stableSince = now
                        awaitingReadback = true
                        record("space-settled", ["elapsedNs": now - started, "attempt": spaceWrites])
                        writePosition()
                    }
                }
            }
            return
        }
        guard repark, frame.origin != target, attempts < 2 else { return }
        attempts += 1
        writePosition()
    }

    func writePosition() {
        var point = target
        guard let position = AXValueCreate(.cgPoint, &point) else { return }
        let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let result = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position)
        record("repark", ["startedNs": start, "status": result.rawValue])
    }
}

private func displayChanged(_ display: CGDirectDisplayID, _ flags: CGDisplayChangeSummaryFlags,
                            _ context: UnsafeMutableRawPointer?) {
    guard let context else { return }
    let trace = Unmanaged<RescueTrace>.fromOpaque(context).takeUnretainedValue()
    trace.record("display-callback", ["display": display, "flags": flags.rawValue])
    if !flags.contains(.beginConfigurationFlag) {
        DispatchQueue.main.async { trace.sample("display-complete", repark: true) }
    }
}

@MainActor private func rescue(_ args: [String]) throws {
    let command = args.count == 7 && args[5] == "observe" ? args[6] : nil
    guard args.count == 6 || command != nil, let pid = Int32(args[1]), let wid = UInt32(args[2]),
          let x = Double(args[3]), let y = Double(args[4]), x.isFinite, y.isFinite,
          ["observe", "repark", "space-settled"].contains(args[5]), AXIsProcessTrusted() else { exit(2) }
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.25)
    var value: CFTypeRef?
    AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value)
    let matches = (value as? [AXUIElement] ?? []).filter { element in
        var title: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &title)
        return ["Parachute Takeover B", "Parachute Takeover B - Google Chrome"].contains(title as? String ?? "")
    }
    let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, wid) as? [[String: Any]]
    guard matches.count == 1, rows?.first?[kCGWindowOwnerPID as String] as? Int32 == pid,
          rows?.first?[kCGWindowName as String] as? String == "Parachute Takeover B" else { exit(3) }
    let trace = RescueTrace(wid, CGPoint(x: x, y: y), matches[0], settlesOnSpace: args[5] == "space-settled")
    if args[5] == "observe" { trace.attempts = 2 }
    let context = Unmanaged.passUnretained(trace).toOpaque()
    let application = NSApplication.shared
    application.setActivationPolicy(.prohibited)
    _ = NSScreen.screens
    guard CGDisplayRegisterReconfigurationCallback(displayChanged, context) == .success else { exit(4) }
    defer { CGDisplayRemoveReconfigurationCallback(displayChanged, context) }
    let appKit = NotificationCenter.default.addObserver(
        forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { _ in MainActor.assumeIsolated { trace.sample("appkit-screen-parameters", repark: true) } }
    let workspace = NSWorkspace.shared.notificationCenter
    let space = workspace.addObserver(
        forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
    ) { _ in MainActor.assumeIsolated { trace.sample("workspace-active-space", repark: true) } }
    defer {
        NotificationCenter.default.removeObserver(appKit)
        workspace.removeObserver(space)
    }
    let sampler = Timer(timeInterval: 0.1, repeats: true) { _ in
        MainActor.assumeIsolated {
            if let command, FileManager.default.fileExists(atPath: command),
               (try? FileManager.default.removeItem(atPath: command)) != nil {
                trace.writePosition()
                trace.sample("after-explicit-repark", repark: false)
            } else {
                trace.sample("sample", repark: true)
            }
        }
    }
    RunLoop.main.add(sampler, forMode: .common)
    defer { sampler.invalidate() }
    let deadline = Timer(timeInterval: args[5] == "space-settled" ? 18 : 9, repeats: false) { _ in exit(0) }
    RunLoop.main.add(deadline, forMode: .common)
    trace.sample("ready", repark: false)
    application.run()
}

private final class Frames: NSObject, SCStreamOutput {
    var samples = 0
    var hashes = Set<UInt64>()

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let buffer = sample.imageBuffer,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                          as? [[SCStreamFrameInfo: Any]])?.first,
              info[.status] as? Int == SCFrameStatus.complete.rawValue,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let bytes = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        var hash: UInt64 = 0xCBF29CE484222325
        for row in strideRows(h) {
            for x in 0..<(w * 4) {
                hash = (hash ^ UInt64(bytes[row * stride + x])) &* 0x100000001B3
            }
        }
        samples += 1
        hashes.insert(hash)
    }

    private func strideRows(_ height: Int) -> StrideTo<Int> { stride(from: 0, to: height, by: 2) }
}

private final class MarkerFrames: NSObject, SCStreamOutput {
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let buffer = sample.imageBuffer,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                          as? [[SCStreamFrameInfo: Any]])?.first,
              info[.status] as? Int == SCFrameStatus.complete.rawValue,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let bytes = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        var count = 0
        var firstX = CVPixelBufferGetWidth(buffer)
        var lastX = -1
        for y in 0..<CVPixelBufferGetHeight(buffer) {
            for x in 0..<CVPixelBufferGetWidth(buffer) {
                let px = bytes + y*stride + x*4
                if px[0] > 235 && px[1] < 24 && px[2] > 235 {
                    count += 1
                    firstX = min(firstX, x)
                    lastX = max(lastX, x)
                }
            }
        }
        let pts = sample.presentationTimeStamp
        let nanos = CMTimeConvertScale(pts, timescale: 1_000_000_000, method: .default).value
        emit(["kind": "physical-marker", "timestampNs": nanos, "observedNs": clock_gettime_nsec_np(CLOCK_UPTIME_RAW),
              "pixels": count, "firstX": firstX, "lastX": lastX])
    }
}

private func rgbImage(_ path: String) -> (width: Int, height: Int, bytes: [UInt8])? {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
          let space = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                              bytesPerRow: image.width * 4, space: space,
                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
          let bytes = ctx.data else { return nil }
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return (image.width, image.height,
            Array(UnsafeBufferPointer(start: bytes.assumingMemoryBound(to: UInt8.self),
                                      count: image.width * image.height * 4)))
}

@main
struct WindowStrip {
    @MainActor static func main() async throws {
        let args = Array(CommandLine.arguments.dropFirst())
        let physical = CGDisplayBounds(CGMainDisplayID())
        if args.first == "rescue" {
            try rescue(args)
            return
        }
        if args == ["geometry"] {
            guard let main = NSScreen.screens.first else { exit(2) }
            let visible = main.visibleFrame
            emit(["display": [physical.minX, physical.minY, physical.width, physical.height],
                  "visible": [visible.minX, main.frame.maxY - visible.maxY, visible.width, visible.height],
                  "notchInset": main.safeAreaInsets.top, "scale": main.backingScaleFactor])
            return
        }
        if args.first == "diff", args.count == 3 || args.count == 5 {
            guard let a = rgbImage(args[1]), let b = rgbImage(args[2]),
                  a.width == b.width, a.height == b.height else { exit(3) }
            var changed = 0, sum = 0, peak = 0
            let start = args.count == 5 ? Int(args[3]) : 0
            let end = args.count == 5 ? Int(args[4]) : a.width
            guard let start, let end, start >= 0, start < end, end <= a.width else { exit(2) }
            for i in stride(from: 0, to: a.bytes.count, by: 4) {
                guard (start..<end).contains((i / 4) % a.width) else { continue }
                let differences = (i..<i+3).map { abs(Int(a.bytes[$0]) - Int(b.bytes[$0])) }
                let error = differences.max()!
                changed += error > 0 ? 1 : 0
                sum += differences.reduce(0, +)
                peak = max(peak, error)
            }
            let pixels = (end - start) * a.height
            emit(["pixels": pixels, "changed": changed, "peakChannelError": peak,
                  "meanChannelError": Double(sum) / Double(pixels * 3)])
            return
        }
        if (args == ["physical-marker"] || args == ["physical-marker", "extended"]), CGPreflightScreenCaptureAccess() {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let screen = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) else { exit(3) }
            let config = SCStreamConfiguration()
            config.width = screen.width
            config.height = screen.height
            config.pixelFormat = kCVPixelFormatType_32BGRA
            config.minimumFrameInterval = CMTime(value: 1, timescale: 12)
            config.showsCursor = false
            let output = MarkerFrames()
            let stream = SCStream(filter: SCContentFilter(display: screen, excludingWindows: []),
                                  configuration: config, delegate: nil)
            try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: .main)
            try await stream.startCapture()
            emit(["kind": "ready", "width": config.width, "height": config.height])
            try await Task.sleep(for: .seconds(args.count == 2 ? 10 : 5))
            try await stream.stopCapture()
            withExtendedLifetime(output) {}
            return
        }
        if args.first == "drag", args.count == 5 {
            let values = args.dropFirst().compactMap(Double.init)
            guard values.count == 4, values.allSatisfy(\.isFinite), CGPreflightPostEventAccess(),
                  NSEvent.pressedMouseButtons == 0 else { exit(2) }
            let start = CGPoint(x: values[0], y: values[1]), end = CGPoint(x: values[2], y: values[3])
            guard physical.contains(start), let source = CGEventSource(stateID: .hidSystemState) else { exit(2) }
            func post(_ type: CGEventType, _ p: CGPoint) {
                let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: p, mouseButton: .left)
                if type == .leftMouseDown { event?.flags = .maskCommand }
                event?.post(tap: .cghidEventTap)
                usleep(40_000)
            }
            post(.mouseMoved, start)
            post(.leftMouseDown, start)
            for fraction in (1...12).map({ Double($0) / 12 }) {
                post(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * fraction,
                                                y: start.y + (end.y - start.y) * fraction))
            }
            post(.leftMouseUp, end)
            return
        }
        if (args.first == "shield" && args.count == 5) || (args.first == "shield-excluding" && args.count == 6) {
            let ownsBackdrop = args.first == "shield-excluding"
            let values = args.suffix(4).compactMap(Double.init)
            guard values.count == 4, values.allSatisfy(\.isFinite) else { exit(2) }
            let rect = CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
            guard physical.contains(rect), !rect.isEmpty, rect.height <= 8 || rect.width <= 8,
                  let main = NSScreen.screens.first else { exit(2) }
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            let panel = NSPanel(contentRect: CGRect(x: rect.minX, y: main.frame.maxY - rect.maxY,
                                                    width: rect.width, height: rect.height),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
            panel.backgroundColor = .black
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            if ownsBackdrop {
                guard #available(macOS 14, *), CGPreflightScreenCaptureAccess(),
                      let wid = UInt32(args[1]), main.backingScaleFactor == 1 else { exit(2) }
                let shareable = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let display = shareable.displays.first(where: { $0.displayID == CGMainDisplayID() }),
                      let excluded = shareable.windows.first(where: { $0.windowID == wid && $0.title == "Parachute Takeover B" })
                else { exit(3) }
                let filter = SCContentFilter(display: display, excludingWindows: [excluded])
                let config = SCStreamConfiguration()
                config.sourceRect = rect.offsetBy(dx: -physical.minX, dy: -physical.minY)
                config.width = Int(rect.width)
                config.height = Int(rect.height)
                config.showsCursor = false
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                let view = NSImageView(frame: NSRect(origin: .zero, size: rect.size))
                view.imageScaling = .scaleAxesIndependently
                view.image = NSImage(cgImage: image, size: rect.size)
                panel.contentView = view
            }
            panel.orderFrontRegardless()
            emit(["kind": "ready", "wid": panel.windowNumber, "level": panel.level.rawValue])
            try await Task.sleep(for: .seconds(9))
            withExtendedLifetime(panel) {}
            return
        }
        let ids = args.dropFirst().compactMap(UInt32.init)
        guard args.first == "capture", args.count == ids.count + 1, (1...3).contains(ids.count),
              Set(ids).count == ids.count, CGPreflightScreenCaptureAccess() else { exit(2) }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        let windows = ids.compactMap { id in
            content.windows.first { $0.windowID == id && $0.title == "Parachute Takeover B" }
        }
        guard windows.count == ids.count else { exit(3) }
        var captures: [(CGWindowID, SCStream, Frames)] = []
        for window in windows {
            let (stream, frames) = try await startCapture(window)
            captures.append((window.windowID, stream, frames))
            emit(["kind": "ready", "wid": window.windowID])
            if captures.count < windows.count { try await Task.sleep(for: .milliseconds(350)) }
        }
        if captures.count > 1 {
            for (_, _, frames) in captures {
                frames.samples = 0
                frames.hashes.removeAll()
            }
        }
        try await Task.sleep(for: .seconds(3))
        let results = captures.map { (wid, _, frames) in
            ["kind": "capture", "wid": wid, "complete": frames.samples, "distinctHashes": frames.hashes.count] as [String: Any]
        }
        for (_, stream, _) in captures { try await stream.stopCapture() }
        for result in results { emit(result) }
    }

    @MainActor private static func startCapture(_ window: SCWindow) async throws -> (SCStream, Frames) {
        let config = SCStreamConfiguration()
        config.width = 320
        config.height = 240
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = false
        config.minimumFrameInterval = CMTime(value: 1, timescale: 8)
        let frames = Frames()
        let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: window),
                              configuration: config, delegate: nil)
        try stream.addStreamOutput(frames, type: .screen, sampleHandlerQueue: .main)
        try await stream.startCapture()
        return (stream, frames)
    }
}

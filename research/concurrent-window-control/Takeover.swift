import AppKit
import ApplicationServices
import Carbon
import CryptoKit
import Darwin
import ScreenCaptureKit

private let titleA = "Parachute Takeover A"
private let titleB = "Parachute Takeover B"
private let bufferedHumanTag: Int64 = 0x50415243
private let replayHumanTag: Int64 = 0x50415244
private let kotoeri = "com.apple.inputmethod.Kotoeri.RomajiTyping"
private let hiragana = kotoeri + ".Japanese"
private let kanaPalette = "com.apple.50onPaletteIM"

private func inputSource(_ id: String) -> TISInputSource? {
    let criteria = [kTISPropertyInputSourceID: id] as CFDictionary
    return (TISCreateInputSourceList(criteria, true)?.takeRetainedValue() as? [TISInputSource])?.first
}

private func currentInputSource() -> String? {
    guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
          let value = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return nil }
    return Unmanaged<CFString>.fromOpaque(value).takeUnretainedValue() as String
}

private func sourceEnabled(_ source: TISInputSource) -> Bool {
    guard let value = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsEnabled) else { return false }
    return Unmanaged<CFBoolean>.fromOpaque(value).takeUnretainedValue() == kCFBooleanTrue
}

private typealias StampField = @convention(c) (CGEvent, UInt32, Int64) -> Void

private struct TapConfig {
    let pid: pid_t
    let window: Int
    let stamp: StampField?
    var human = 0
    var agent = 0
    var disabled = false
}

private func tapKeys(pid: pid_t, window: Int, rewrite: Bool) -> Bool {
    let handle = rewrite ? dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY) : nil
    defer { if let handle { dlclose(handle) } }
    let stamp = handle.flatMap { dlsym($0, "SLEventSetIntegerValueField") }
        .map { unsafeBitCast($0, to: StampField.self) }
    guard !rewrite || stamp != nil else { return false }
    var config = TapConfig(pid: pid, window: window, stamp: stamp)
    return withUnsafeMutablePointer(to: &config) { ptr in
        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
        guard let tap = CGEvent.tapCreateForPid(pid: pid, place: .tailAppendEventTap,
                options: rewrite ? .defaultTap : .listenOnly, eventsOfInterest: CGEventMask(mask),
                callback: { _, type, event, data in
                    let config = data!.assumingMemoryBound(to: TapConfig.self)
                    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                        config.pointee.disabled = true
                        return Unmanaged.passUnretained(event)
                    }
                    let tag = event.getIntegerValueField(.eventSourceUserData)
                    if tag == humanTag { config.pointee.human += 1 }
                    if tag == agentTag {
                        config.pointee.agent += 1
                        if let stamp = config.pointee.stamp {
                            stamp(event, 40, Int64(config.pointee.pid))
                            for field: UInt32 in [51, 91, 92] { stamp(event, field, Int64(config.pointee.window)) }
                        }
                    }
                    return Unmanaged.passUnretained(event)
                }, userInfo: ptr),
              let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else { return false }
        let loop = CFRunLoopGetCurrent()
        CFRunLoopAddSource(loop, source, .defaultMode)
        defer {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFRunLoopRemoveSource(loop, source, .defaultMode)
            CFMachPortInvalidate(tap)
        }
        emit("tap-ready", ["rewrite": rewrite, "placement": "tail"])
        CFRunLoopRunInMode(.defaultMode, 1.6, false)
        emit("tap-result", ["agent": ptr.pointee.agent, "human": ptr.pointee.human, "disabled": ptr.pointee.disabled])
        return !ptr.pointee.disabled
    }
}

private func attr(_ name: String, of element: AXUIElement) -> String? {
    ax(element, name) as? String
}

private func set(_ attr: String, _ value: CFTypeRef, on element: AXUIElement) -> AXError {
    AXUIElementSetAttributeValue(element, attr as CFString, value)
}

private func perform(_ action: String, _ element: AXUIElement) -> AXError {
    AXUIElementPerformAction(element, action as CFString)
}

private func rect(_ window: AXUIElement) -> CGRect? {
    guard let p = ax(window, "AXPosition"), CFGetTypeID(p) == AXValueGetTypeID(),
          let s = ax(window, "AXSize"), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
    var point = CGPoint.zero
    var size = CGSize.zero
    guard AXValueGetValue(unsafeDowncast(p, to: AXValue.self), .cgPoint, &point),
          AXValueGetValue(unsafeDowncast(s, to: AXValue.self), .cgSize, &size) else { return nil }
    return CGRect(origin: point, size: size)
}

private func cgRect(_ row: [String: Any]) -> CGRect? {
    guard let bounds = row[kCGWindowBounds as String] as? [String: Double],
          let x = bounds["X"], let y = bounds["Y"], let w = bounds["Width"], let h = bounds["Height"] else { return nil }
    return CGRect(x: x, y: y, width: w, height: h)
}

private func element(_ root: AXUIElement, _ roles: [String], label: String? = nil, depth: Int = 0) -> AXUIElement? {
    if let role = attr("AXRole", of: root), roles.contains(role),
       label == nil || ["AXTitle", "AXDescription", "AXValue", "AXHelp"].contains(where: { attr($0, of: root) == label }) {
        return root
    }
    guard depth < 14 else { return nil }
    for child in ax(root, "AXChildren") as? [AXUIElement] ?? [] {
        if let found = element(child, roles, label: label, depth: depth + 1) { return found }
    }
    return nil
}

private func focusedWindow(_ app: AXUIElement) -> AXUIElement? {
    guard let focused = ax(app, "AXFocusedWindow"), CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
    return unsafeDowncast(focused, to: AXUIElement.self)
}

private func actions(_ element: AXUIElement) -> [String] {
    var names: CFArray?
    AXUIElementCopyActionNames(element, &names)
    return names as? [String] ?? []
}

private func settable(_ name: String, _ element: AXUIElement) -> Bool {
    var value = DarwinBoolean(false)
    return AXUIElementIsAttributeSettable(element, name as CFString, &value) == .success && value.boolValue
}

@MainActor
private struct ChromePair {
    let pid: pid_t
    let app: AXUIElement

    init?(_ pid: pid_t) {
        let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
        let testing = ProcessInfo.processInfo.environment["PARACHUTE_CHROME_FOR_TESTING"] == "1"
        guard AXIsProcessTrusted(),
              bundle == "com.google.Chrome" || (testing && bundle == "com.google.chrome.for.testing") else { return nil }
        self.pid = pid
        app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
    }

    func window(_ title: String) -> AXUIElement? {
        let matches = (ax(app, "AXWindows") as? [AXUIElement] ?? []).filter {
            let name = attr("AXTitle", of: $0) ?? ""
            return name == title || name.hasPrefix(title + " - ")
        }
        return matches.count == 1 ? matches.first : nil
    }

    func windowID(_ candidate: AXUIElement, includeOffscreen: Bool = false) -> Int? {
        guard let frame = rect(candidate) else { return nil }
        let candidates = includeOffscreen ?
            (CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []) : windows()
        let matches = candidates.filter { row in
            row[kCGWindowOwnerPID as String] as? Int32 == pid
                && row[kCGWindowLayer as String] as? Int == 0 && cgRect(row) == frame
        }
        guard matches.count == 1 else { return nil }
        return matches[0][kCGWindowNumber as String] as? Int
    }

    func humanFocus(_ a: Int, _ b: Int) -> Bool {
        guard front() == pid, topAmong([a, b]).first == a, let window = focusedWindow(app) else { return false }
        let name = attr("AXTitle", of: window) ?? ""
        return name == titleA || name.hasPrefix(titleA + " - ")
    }

    func state(_ a: Int, _ b: Int) -> [String: Any] {
        let pointer = CGEvent(source: nil)?.location ?? .zero
        let name = focusedWindow(app).flatMap { attr("AXTitle", of: $0) }
        let frontPID = front()
        let order = topAmong([a, b])
        let isA = name == titleA || name?.hasPrefix(titleA + " - ") == true
        return ["front": frontPID, "aFocused": frontPID == pid && order.first == a && isA, "z": order,
                "x": pointer.x, "y": pointer.y, "focusedWindow": name.map {
                    isA ? "A" : $0.hasPrefix(titleB) ? "B" : "other"
                } ?? "unavailable"]
    }

    func age() -> Double {
        [CGEventType.keyDown, .keyUp, .flagsChanged, .mouseMoved, .leftMouseDown, .rightMouseDown,
         .otherMouseDown, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel].map {
            CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0)
        }.min() ?? 0
    }
}

@MainActor
private func enable(_ pair: ChromePair, _ target: AXUIElement, _ method: String) {
    let before = element(target, ["AXWebArea"]) != nil
    emit("enable-before", ["method": method, "web": before])
    var observer: AXObserver?
    if method == "observer" || method == "observer-manual" {
        let status = AXObserverCreate(pair.pid, { _, _, _, _ in }, &observer)
        emit("observer-create", ["status": status.rawValue])
        if let observer {
            for (recipient, notice) in [(pair.app, "AXFocusedUIElementChanged"), (target, "AXLayoutChanged")] {
                let result = AXObserverAddNotification(observer, recipient, notice as CFString, nil)
                emit("observer-add", ["notification": notice, "status": result.rawValue])
            }
            CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        if method == "observer-manual" { RunLoop.current.run(until: Date().addingTimeInterval(0.3)) }
    }
    if let attribute = ["enhanced": "AXEnhancedUserInterface", "manual": "AXManualAccessibility",
                        "observer-manual": "AXManualAccessibility"][method] {
        let status = set(attribute, NSNumber(value: true), on: pair.app)
        emit("enable-set", ["attribute": attribute, "status": status.rawValue,
                            "readback": ax(pair.app, attribute) as? Bool ?? false])
    }
    for index in 0..<45 {
        let visible = element(target, ["AXWebArea"]) != nil
        emit("enable-poll", ["index": index, "web": visible])
        if visible { break }
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    }
    if let observer {
        CFRunLoopRemoveSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .defaultMode)
    }
}

private func position(_ window: AXUIElement, _ position: CGPoint) -> AXError {
    var p = position
    guard let value = AXValueCreate(.cgPoint, &p) else { return .illegalArgument }
    return set("AXPosition", value, on: window)
}

private func resize(_ window: AXUIElement, _ size: CGSize) -> AXError {
    var size = size
    guard let value = AXValueCreate(.cgSize, &size) else { return .illegalArgument }
    return set("AXSize", value, on: window)
}

@MainActor
private final class MirrorView: NSView {
    var image: NSImage? { didSet { needsDisplay = true } }
    var click: ((CGPoint) -> Void)?
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        image?.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        emit("mirror-pointer", ["inImage": bounds.contains(p), "agentTagged": event.cgEvent?.getIntegerValueField(.eventSourceUserData) == agentTag])
        guard bounds.contains(p) else { return }
        click?(CGPoint(x: p.x / bounds.width, y: p.y / bounds.height))
    }
}

@MainActor
private final class MirrorTextField: NSTextField {
    var relay: ((String) -> Bool)?
    override func setAccessibilityValue(_ accessibilityValue: Any?) {
        if let value = accessibilityValue as? String, relay?(value) == true { stringValue = value }
    }
}

@MainActor
private final class ChromeMirror {
    let panel: NSPanel
    private let view: MirrorView
    private let pair: ChromePair
    private let a: Int
    private let b: Int
    private let window: AXUIElement
    private let displayID: CGDirectDisplayID
    private var frame: CGRect?
    private var frameTime: UInt64 = 0
    private var incrementPoint: CGPoint?

    init(pair: ChromePair, a: Int, b: Int, window: AXUIElement, screen: NSScreen, displayID: CGDirectDisplayID) {
        self.pair = pair
        self.a = a
        self.b = b
        self.window = window
        self.displayID = displayID
        let display = screen.visibleFrame
        panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 490, height: 540),
                        styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        view = MirrorView(frame: CGRect(x: 0, y: 85, width: 490, height: 455))
        panel.title = "Chrome B — Parachute mirror fixture"
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        view.click = { [weak self] in _ = self?.send("coordinate", point: $0) }
        let increment = NSButton(title: "Increment Chrome B", target: self, action: #selector(click))
        increment.frame = CGRect(x: 4, y: 8, width: 140, height: 32)
        let scroll = NSButton(title: "Scroll Chrome B", target: self, action: #selector(scroll))
        let scrollArea = NSScrollView(frame: view.frame)
        scrollArea.setAccessibilityLabel("Chrome B scroll area")
        scroll.frame = CGRect(x: 146, y: 8, width: 140, height: 32)
        view.frame.origin = .zero
        scrollArea.documentView = view
        let text = MirrorTextField(frame: CGRect(x: 294, y: 12, width: 190, height: 24))
        text.setAccessibilityLabel("Chrome B test text")
        text.relay = { [weak self] in self?.send("text", text: $0) == true }
        text.target = self
        text.action = #selector(commitText(_:))
        let hitTest = NSButton(title: "Test mirrored button position", target: self, action: #selector(hitTestIncrement))
        hitTest.frame = CGRect(x: 4, y: 43, width: 232, height: 32)
        for control in [increment, scrollArea, scroll, text, hitTest] as [NSView] { panel.contentView?.addSubview(control) }
        panel.setFrameOrigin(CGPoint(x: display.maxX - 540, y: display.midY - 280))
        panel.orderFrontRegardless()
    }

    func launch() {
        let watchdog = Timer(timeInterval: 20, repeats: false) { _ in
            emit("mirror-stop", ["reason": "watchdog"])
            exit(0)
        }
        RunLoop.main.add(watchdog, forMode: .common)
        Task { @MainActor in
            await run()
            NSApplication.shared.terminate(nil)
        }
        NSApplication.shared.run()
    }

    @objc private func click() { _ = send("click") }
    @objc private func scroll() { _ = send("scroll") }
    @objc private func commitText(_ field: NSTextField) { _ = send("text", text: field.stringValue) }
    @objc private func hitTestIncrement() {
        if let incrementPoint { _ = send("coordinate", point: incrementPoint) }
    }

    private func valid() -> Bool {
        pair.humanFocus(a, b) && pair.windowID(window, includeOffscreen: true) == b
    }

    private func send(_ op: String, text: String? = nil, point: CGPoint? = nil) -> Bool {
        func record(_ status: AXError, hit: String = "") -> Bool {
            emit("mirror-relay", ["op": op, "status": status.rawValue, "hit": hit])
            return status == .success
        }
        guard valid(), let web = element(window, ["AXWebArea"]) else { return record(.invalidUIElement) }
        switch op {
        case "coordinate", "click":
            guard let button = element(web, ["AXButton"], label: "Fixture increment") else { return record(.noValue) }
            if let point {
                guard let frame, frame == rect(window),
                      clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - frameTime < 800_000_000 else { return record(.cannotComplete) }
                let p = CGPoint(x: frame.minX + point.x * frame.width, y: frame.minY + point.y * frame.height)
                var hit: AXUIElement?
                let status = AXUIElementCopyElementAtPosition(pair.app, Float(p.x), Float(p.y), &hit)
                let label = hit.flatMap { attr("AXRole", of: $0) } ?? ""
                var current = hit
                for _ in 0..<4 {
                    guard let entry = current, !CFEqual(entry, button) else { break }
                    current = ax(entry, "AXParent").flatMap {
                        CFGetTypeID($0) == AXUIElementGetTypeID() ? unsafeDowncast($0, to: AXUIElement.self) : nil
                    }
                }
                guard status == .success, let current, CFEqual(current, button) else {
                    emit("mirror-hit-miss", ["x": p.x, "y": p.y, "hitStatus": status.rawValue])
                    return record(.noValue, hit: label)
                }
            }
            guard valid(), actions(button).contains("AXPress") else { return record(.actionUnsupported) }
            return record(perform("AXPress", button), hit: "AXButton")
        case "text":
            guard text == targetText, let field = element(web, ["AXTextField"], label: "Fixture text"),
                  settable("AXValue", field), valid() else { return record(.illegalArgument) }
            return record(set("AXValue", targetText as CFString, on: field))
        case "scroll":
            guard let bottom = element(web, ["AXButton"], label: "Fixture scroll destination"),
                  actions(bottom).contains("AXScrollToVisible"), valid() else { return record(.actionUnsupported) }
            return record(perform("AXScrollToVisible", bottom))
        default: return record(.illegalArgument)
        }
    }

    private func run() async {
        let deadline = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + 20_000_000_000
        defer { panel.orderOut(nil) }
        var displayed = false
        while clock_gettime_nsec_np(CLOCK_UPTIME_RAW) < deadline, valid() {
            do {
                let list = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
                guard let target = list.windows.first(where: { Int($0.windowID) == b && $0.owningApplication?.processID == pair.pid }),
                      let original = rect(window) else { emit("mirror-stop", ["reason": "capture target missing"]); return }
                let filter = SCContentFilter(desktopIndependentWindow: target)
                let config = SCStreamConfiguration()
                config.width = Int(original.width)
                config.height = Int(original.height)
                config.showsCursor = false
                config.ignoreShadowsSingleWindow = true
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                guard valid(), rect(window) == original else { break }
                frame = original
                frameTime = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
                view.image = NSImage(cgImage: image, size: original.size)
                let clock = CGRect(x: image.width - 116, y: image.height - 28, width: 108, height: 24)
                if let crop = image.cropping(to: clock),
                   let bitmap = CGContext(data: nil, width: crop.width, height: crop.height, bitsPerComponent: 8,
                                          bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) {
                    bitmap.draw(crop, in: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
                    if let bytes = bitmap.data {
                        let data = Data(bytes: bytes, count: bitmap.bytesPerRow * bitmap.height)
                        emit("mirror-frame", ["hash": SHA256.hash(data: data).description, "wid": b])
                    }
                }
                if !displayed, let web = element(window, ["AXWebArea"]),
                   let control = element(web, ["AXButton"], label: "Fixture increment"),
                   let button = rect(control), original.contains(button),
                   let panelRect = windows().first(where: { $0[kCGWindowNumber as String] as? Int == panel.windowNumber &&
                       $0[kCGWindowOwnerPID as String] as? Int32 == getpid() }).flatMap(cgRect) {
                    let normalized = CGPoint(x: (button.midX - original.minX) / original.width,
                                             y: (button.midY - original.minY) / original.height)
                    let logical = CGPoint(x: normalized.x * view.bounds.width, y: normalized.y * view.bounds.height)
                    let appPoint = panel.convertPoint(toScreen: view.convert(logical, to: nil))
                    let point = CGPoint(x: appPoint.x, y: CGDisplayBounds(CGMainDisplayID()).height - appPoint.y)
                    if panelRect.contains(point), CGDisplayBounds(displayID).contains(panelRect) {
                        incrementPoint = normalized
                        emit("mirror-ready", ["wid": panel.windowNumber, "x": point.x, "y": point.y, "display": displayID,
                                              "panelFrame": [panelRect.minX, panelRect.minY, panelRect.width, panelRect.height]])
                        displayed = true
                    }
                }
            } catch {
                emit("mirror-stop", ["reason": String(describing: error)]); return
            }
            try? await Task.sleep(for: .milliseconds(190))
        }
        emit("mirror-stop", ["reason": "watchdog or target changed"])
    }
}

@MainActor
private func driveMirror(_ args: [String]) -> Bool {
    guard args.count == 7, let chrome = Int32(args[1]), let pid = Int32(args[2]), let wid = Int(args[3]),
          let x = Double(args[5]), let y = Double(args[6]), front() == chrome,
          AXIsProcessTrusted(), labWindow(pid, wid, executable: "takeover") else { return false }
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.25)
    let matches = (ax(app, "AXWindows") as? [AXUIElement] ?? []).filter {
        attr("AXTitle", of: $0) == "Chrome B — Parachute mirror fixture"
    }
    guard matches.count == 1, let panel = matches.first, let frame = rect(panel),
          windows().contains(where: { $0[kCGWindowNumber as String] as? Int == wid && cgRect($0) == frame })
    else { return false }
    if args[4] == "pid" {
        let point = CGPoint(x: x, y: y)
        guard frame.contains(point), CGPreflightPostEventAccess() else { return false }
        for type: CGEventType in [.leftMouseDown, .leftMouseUp] {
            guard front() == chrome, labWindow(pid, wid, executable: "takeover"),
                  let event = CGEvent(mouseEventSource: CGEventSource(stateID: .privateState),
                                      mouseType: type, mouseCursorPosition: point, mouseButton: .left) else { return false }
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(wid))
            event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(wid))
            event.setIntegerValueField(.eventSourceUserData, value: agentTag)
            event.postToPid(pid)
        }
        emit("mirror-driver", ["op": "pid-click"])
        usleep(140_000)
    } else if ["ax", "point"].contains(args[4]) {
        let label = args[4] == "ax" ? "Increment Chrome B" : "Test mirrored button position"
        guard let button = element(panel, ["AXButton"], label: label),
              front() == chrome else { return false }
        let status = perform("AXPress", button)
        emit("mirror-driver", ["op": args[4] == "ax" ? "click" : "point-test", "status": status.rawValue])
        guard status == .success else { return false }
        usleep(140_000)
    } else { return false }
    guard front() == chrome, labWindow(pid, wid, executable: "takeover") else {
        emit("mirror-driver-target-changed", ["front": front()]); return false
    }
    guard let field = element(panel, ["AXTextField"], label: "Chrome B test text"),
          let scroll = element(panel, ["AXButton"], label: "Scroll Chrome B") else {
        emit("mirror-driver-controls-missing"); return false
    }
    let wrote = set("AXValue", targetText as CFString, on: field)
    emit("mirror-driver", ["op": "text", "status": wrote.rawValue])
    guard front() == chrome else { return false }
    let scrolled = perform("AXPress", scroll)
    emit("mirror-driver", ["op": "scroll", "status": scrolled.rawValue])
    return wrote == .success && scrolled == .success
}

@main
@MainActor
struct Takeover {
    static func main() async {
        _ = NSApplication.shared
        _ = NSScreen.screens
        let args = Array(CommandLine.arguments.dropFirst())
        if args == ["display-spaces"] {
            guard let spaces = skyDisplaySpaces() else { exit(4) }
            emit("display-spaces", ["separate": NSScreen.screensHaveSeparateSpaces, "displays": spaces])
            return
        }
        if args.first == "mirror-drive" {
            guard driveMirror(args) else { emit("mirror-driver-refused"); exit(4) }
            return
        }
        if args.first == "mirror-display-released" {
            guard args.count == 2, let id = UInt32(args[1]), id != CGMainDisplayID() else { exit(3) }
            for _ in 0..<20 {
                var displays = [CGDirectDisplayID](repeating: 0, count: 16)
                var count: UInt32 = 0
                if CGGetOnlineDisplayList(UInt32(displays.count), &displays, &count) == .success,
                   count < displays.count, !displays.prefix(Int(count)).contains(id) {
                    emit("mirror-display-released", ["did": id, "online": displays.prefix(Int(count)).map(Int.init)]); return
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            exit(4)
        }
        if args == ["ime-state"] {
            guard let current = currentInputSource() else { exit(4) }
            emit("ime-state", ["current": current, "available": inputSource(hiragana) != nil,
                               "parentEnabled": inputSource(kotoeri).map(sourceEnabled) == true,
                               "paletteEnabled": inputSource(kanaPalette).map(sourceEnabled) == true])
            return
        }
        if args.first == "ime-restore" {
            guard args.count == 4, args[2...3].allSatisfy({ ["enabled", "disabled"].contains($0) }),
                  let original = inputSource(args[1]), let parent = inputSource(kotoeri) else { exit(4) }
            let selection = currentInputSource() == args[1] ? noErr : TISSelectInputSource(original)
            let disable = args[2] == "disabled" && sourceEnabled(parent) ? TISDisableInputSource(parent) : noErr
            let palette = inputSource(kanaPalette)
            let paletteDisable = args[3] == "disabled" && palette.map(sourceEnabled) == true
                ? palette.map(TISDisableInputSource) ?? noErr : noErr
            let current = currentInputSource() ?? ""
            let enabled = sourceEnabled(parent)
            let paletteEnabled = palette.map(sourceEnabled) == true
            emit("ime-restore", ["selection": selection, "disable": disable, "current": current, "parentEnabled": enabled,
                                 "paletteDisable": paletteDisable, "paletteEnabled": paletteEnabled])
            guard selection == noErr, disable == noErr, paletteDisable == noErr, current == args[1],
                  enabled == (args[2] == "enabled"), paletteEnabled == (args[3] == "enabled") else { exit(4) }
            return
        }
        if args == ["ime-env"] {
            let enabled = TISCreateInputSourceList([kTISPropertyInputSourceIsEnabled: true] as CFDictionary,
                                                   false).takeRetainedValue() as NSArray
            let ids = enabled.compactMap { source -> String? in
                guard let pointer = TISGetInputSourceProperty((source as! TISInputSource), kTISPropertyInputSourceID)
                else { return nil }
                return Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String
            }
            emit("ime-env", ["enabled": ids])
            return
        }
        if args == ["sky-move-self"] {
            guard NSApplication.shared.setActivationPolicy(.accessory) else { exit(3) }
            let panel = NSPanel(contentRect: CGRect(x: 120, y: 120, width: 240, height: 180),
                                styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.orderFrontRegardless()
            defer { panel.orderOut(nil) }
            try? await Task.sleep(for: .milliseconds(300))
            let id = panel.windowNumber
            guard let start = windowFrame(id, pid: getpid()) else {
                emit("refused", ["reason": "self-move panel not visible", "id": id])
                exit(3)
            }
            for symbol in ["SLSMoveWindow", "CGSMoveWindow"] {
                guard let origin = windowFrame(id, pid: getpid())?.origin else { exit(3) }
                let destination = CGPoint(x: origin.x + 50, y: origin.y + 50)
                let status = skyMove(UInt32(id), destination, symbol: symbol)
                try? await Task.sleep(for: .milliseconds(300))
                let actual = windowFrame(id, pid: getpid())?.origin
                emit("sky-move-self", ["symbol": symbol, "status": status ?? -1, "moved": actual == destination])
            }
            _ = skyMove(UInt32(id), start.origin, symbol: "SLSMoveWindow")
            return
        }
        if args.first == "observe-ime", args.count == 2, let pid = Int32(args[1]), let pair = ChromePair(pid) {
            var observer: AXObserver?
            guard AXObserverCreate(pid, { _, node, name, _ in
                emit("focus-notice", ["name": name as String, "role": attr("AXRole", of: node) ?? "",
                                      "title": attr("AXTitle", of: node) ?? ""])
            }, &observer) == .success, let observer else { exit(4) }
            let statuses = ["AXFocusedUIElementChanged", "AXFocusedWindowChanged"].map {
                AXObserverAddNotification(observer, pair.app, $0 as CFString, nil).rawValue
            }
            let center = DistributedNotificationCenter.default()
            let names = ["NSTextInputContextKeyboardSelectionDidChangeNotification",
                         "com.apple.Carbon.TISNotifySelectedKeyboardInputSourceChanged"]
            let tokens = names.map { name in
                center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { note in
                    emit("distributed-notice", ["name": note.name.rawValue])
                }
            }
            defer { tokens.forEach { center.removeObserver($0) } }
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
            emit("observer-ready", ["statuses": statuses])
            try? await Task.sleep(for: .seconds(9))
            return
        }
        if args.first == "matrix", args.count == 6, let pid = Int32(args[1]), AXIsProcessTrusted() {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.2)
            let title = args[2]
            let appWindows = ax(app, "AXWindows") as? [AXUIElement] ?? []
            let matches = appWindows.filter {
                let name = attr("AXTitle", of: $0) ?? ""
                if name == title || name.hasPrefix(title + " - ") { return true }
                if title.hasPrefix("ParachuteProbe-"), name == title + ".txt" { return true }
                guard title.hasPrefix("ParachuteProbe-"), let raw = ax($0, "AXDocument") as? String,
                      let url = URL(string: raw), url.isFileURL else { return false }
                return url.deletingPathExtension().lastPathComponent == title
            }
            guard matches.count == 1, let window = matches.first else {
                emit("matrix-window-unavailable", ["title": title, "matches": matches.count, "windowCount": appWindows.count])
                exit(4)
            }
            let mode = args[3]
            let role = args[4]
            let name = args[5]
            if mode == "inventory" {
                for node in descendants(window) {
                    emit("matrix-node", ["role": attr("AXRole", of: node) ?? "", "title": attr("AXTitle", of: node) ?? "",
                                         "description": attr("AXDescription", of: node) ?? "", "actions": actions(node)])
                }
                return
            }
            func snapshot() -> [String: Any] {
                let focused = focusedWindow(app)
                let pointer = CGEvent(source: nil)?.location ?? .zero
                return ["front": front(), "focused": focused.flatMap { attr("AXTitle", of: $0) } ?? "",
                        "pointer": [pointer.x, pointer.y], "targetFocused": focused.map { CFEqual($0, window) } ?? false]
            }
            if mode == "reassert" {
                guard title == "Parachute IME A", front() == pid, let frame = rect(window) else { exit(4) }
                let matches = windows().filter {
                    $0[kCGWindowOwnerPID as String] as? Int32 == pid && cgRect($0) == frame
                }
                guard matches.count == 1, let id = matches[0][kCGWindowNumber as String] as? UInt32 else { exit(4) }
                let status = skyFocus(UInt32(id))
                emit("matrix-reassert", ["status": status ?? -1, "state": snapshot()])
                if status != 0 { exit(4) }
                return
            }
            if mode == "layout" || mode == "layout-covered" {
                let x = mode == "layout-covered" ? (title.hasSuffix(" A") ? 40.0 : 85.0)
                    : (title.hasSuffix(" A") ? 40.0 : 790.0)
                let cover = mode == "layout-covered" && title.hasSuffix(" A")
                let size = resize(window, CGSize(width: cover ? 800 : 700, height: cover ? 730 : 650))
                try? await Task.sleep(for: .milliseconds(275))
                let move = position(window, CGPoint(x: x, y: cover ? 70 : 100))
                try? await Task.sleep(for: .milliseconds(275))
                let frame = rect(window) ?? .zero
                emit("matrix-layout", ["size": size.rawValue, "move": move.rawValue,
                                       "frame": [frame.minX, frame.minY, frame.width, frame.height]])
                if size != .success || move != .success { exit(4) }
                return
            }
            if mode == "watch" {
                var observer: AXObserver?
                _ = AXObserverCreate(pid, { _, _, name, _ in
                    emit("matrix-focus-notice", ["name": name as String])
                }, &observer)
                if let observer {
                    for name in ["AXFocusedUIElementChanged", "AXFocusedWindowChanged"] {
                        _ = AXObserverAddNotification(observer, app, name as CFString, nil)
                    }
                    CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
                }
                let center = DistributedNotificationCenter.default()
                let token = center.addObserver(forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
                                               object: nil, queue: .main) { _ in emit("matrix-input-source-notice") }
                defer {
                    center.removeObserver(token)
                    if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode) }
                }
                let end = ProcessInfo.processInfo.systemUptime + 8
                while ProcessInfo.processInfo.systemUptime < end {
                    var state = snapshot()
                    if let value = ax(app, "AXFocusedUIElement"), CFGetTypeID(value) == AXUIElementGetTypeID() {
                        let field = unsafeDowncast(value, to: AXUIElement.self)
                        state["role"] = attr("AXRole", of: field) ?? ""
                        state["title"] = attr("AXTitle", of: field) ?? ""
                        for (key, name) in [("markedRange", "AXMarkedRange"), ("selection", "AXSelectedTextRange")] {
                            if let value = ax(field, name), CFGetTypeID(value) == AXValueGetTypeID() {
                                var range = CFRange()
                                if AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cfRange, &range) {
                                    state[key] = [range.location, range.length]
                                }
                            }
                        }
                    }
                    let all = windows()
                    state["windows"] = all.filter {
                        $0[kCGWindowOwnerPID as String] as? Int32 == pid && $0[kCGWindowLayer as String] as? Int == 0
                    }.compactMap { row -> [Double]? in
                        guard let id = row[kCGWindowNumber as String] as? Int, let frame = cgRect(row) else { return nil }
                        return [Double(id), frame.minX, frame.minY, frame.width, frame.height]
                    }
                    state["inputWindows"] = all.filter {
                        let name = $0[kCGWindowOwnerName as String] as? String ?? ""
                        return name.contains("TextInput") || name.contains("JapaneseIM")
                    }.compactMap { $0[kCGWindowNumber as String] as? Int }
                    state["source"] = currentInputSource() ?? ""
                    emit("matrix-watch", state)
                    try? await Task.sleep(for: .milliseconds(5))
                }
                return
            }
            if mode == "state" {
                let focused = ax(app, "AXFocusedUIElement")
                var state = snapshot()
                if let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() {
                    let node = unsafeDowncast(focused, to: AXUIElement.self)
                    let value = attr("AXValue", of: node) ?? ""
                    state["editorValue"] = ["", "か", "ka", "sample1", "synthetic"].contains(value) ? value : "<other>"
                    state["markedRangeAvailable"] = ax(node, "AXMarkedRange") != nil
                    state["selectionRangeAvailable"] = ax(node, "AXSelectedTextRange") != nil
                }
                emit("matrix-state", state)
                return
            }
            if ["compose", "confirm", "search", "cancel", "new-window"].contains(mode) {
                let setup = mode == "search" || mode == "new-window"
                guard CGPreflightPostEventAccess(), front() == pid, let focused = focusedWindow(app),
                      CFEqual(focused, window), setup || currentInputSource() == hiragana else {
                    emit("matrix-refused", ["state": snapshot(), "source": currentInputSource() ?? ""])
                    exit(4)
                }
                let source = CGEventSource(stateID: .privateState)
                let keys = mode == "compose" ? [kVK_ANSI_K, kVK_ANSI_A] :
                    mode == "search" ? [kVK_ANSI_F] : mode == "new-window" ? [kVK_ANSI_N] :
                    mode == "cancel" ? [kVK_Escape] : [kVK_Return]
                for key in keys {
                    guard front() == pid, focusedWindow(app).map({ CFEqual($0, window) }) == true else { exit(4) }
                    for down in [true, false] {
                        guard let event = CGEvent(keyboardEventSource: source, virtualKey: UInt16(key), keyDown: down) else { exit(4) }
                        event.flags = setup ? .maskCommand : []
                        event.setIntegerValueField(.eventSourceUserData, value: humanTag)
                        event.post(tap: .cghidEventTap)
                    }
                    try? await Task.sleep(for: .milliseconds(100))
                }
                return
            }
            if mode == "close" {
                guard let button = ax(window, "AXCloseButton"), CFGetTypeID(button) == AXUIElementGetTypeID(),
                      perform("AXPress", unsafeDowncast(button, to: AXUIElement.self)) == .success else { exit(4) }
                return
            }
            guard let node = element(window, [role], label: name == "-" ? nil : name) else {
                emit("matrix-node-unavailable", ["role": role, "label": name])
                exit(4)
            }
            let status: AXError
            switch mode {
            case "focus":
                _ = perform("AXRaise", window)
                status = set("AXFocused", kCFBooleanTrue, on: node)
            case "value": status = set("AXValue", "sample1" as CFString, on: node)
            case "press": status = perform("AXPress", node)
            default: exit(2)
            }
            let value = attr("AXValue", of: node) ?? ""
            emit("matrix-op", ["status": status.rawValue, "actions": actions(node),
                               "value": ["", "sample1", "synthetic"].contains(value) ? value : "<other>",
                               "state": snapshot()])
            if status != .success { exit(4) }
            return
        }
        if (3...4).contains(args.count), args[0] == "placement-menu", let pid = Int32(args[1]), let pair = ChromePair(pid),
           let aWindow = pair.window(titleA), let a = pair.windowID(aWindow), front() == pid,
           let focused = focusedWindow(pair.app), CFEqual(focused, aWindow) {
            let new = args[2] == "new"
            guard new || args[2] == "restore" else { exit(2) }
            guard let bar = ax(pair.app, "AXMenuBar"), CFGetTypeID(bar) == AXUIElementGetTypeID(),
                  let menu = element(unsafeDowncast(bar, to: AXUIElement.self), ["AXMenuBarItem"],
                                     label: new ? "File" : "History") else { exit(4) }
            let labels = new ? ["New Window"] : ["Reopen Closed Window", "Reopen Closed Tab", "Restore Window"]
            guard let item = labels.lazy.compactMap({ element(menu, ["AXMenuItem"], label: $0) }).first else {
                let children = (ax(menu, "AXChildren") as? [AXUIElement] ?? []).flatMap {
                    ax($0, "AXChildren") as? [AXUIElement] ?? []
                }
                emit("menu-inventory", ["titles": children.compactMap { attr("AXTitle", of: $0) }])
                exit(4)
            }
            let old = Set(windows().filter { $0[kCGWindowOwnerPID as String] as? Int32 == pid }
                .compactMap { $0[kCGWindowNumber as String] as? Int })
            let status = perform("AXPress", item)
            try? await Task.sleep(for: .milliseconds(420))
            let added = windows().filter {
                $0[kCGWindowOwnerPID as String] as? Int32 == pid && $0[kCGWindowLayer as String] as? Int == 0
                && !old.contains($0[kCGWindowNumber as String] as? Int ?? -1)
            }
            let frames = added.compactMap(cgRect)
            let overlap = args.count == 4 ? UInt32(args[3]).map { display in
                frames.map { frame -> Double in
                    let clip = frame.intersection(CGDisplayBounds(display))
                    return clip.isNull ? 0 : clip.width
                }
            } ?? [] : []
            emit("menu-result", ["status": status.rawValue, "newBounds": frames.map { [$0.minX,$0.minY,$0.width,$0.height] },
                                 "virtualWidth": overlap,
                                 "aStillFocused": focusedWindow(pair.app).map { CFEqual($0, aWindow) } ?? false,
                                 "a": a])
            return
        }
        guard args.count >= 2, let pid = Int32(args[1]), let pair = ChromePair(pid),
              let aWindow = pair.window(titleA), let bWindow = pair.window(titleB) else {
            emit("refused", ["reason": "requires Chrome AX and two unique Parachute fixture windows"])
            exit(2)
        }
        if args[0] == "layout" {
            guard let screen = NSScreen.screens.first, screen.frame.width >= 1450 else { exit(3) }
            let primary = CGDisplayBounds(CGMainDisplayID())
            let wideA = args.count == 3 && args[2] == "cover"
            for (window, x, size) in [(bWindow, 790.0, CGSize(width: wideA ? 630 : 700, height: wideA ? 535 : 650)),
                                      (aWindow, 40.0, CGSize(width: wideA ? 800 : 700, height: wideA ? 730 : 650))] {
                let size = resize(window, size)
                usleep(250_000)
                let moved = position(window, CGPoint(x: primary.minX + x, y: primary.minY + 100))
                usleep(300_000)
                let frame = rect(window) ?? .zero
                emit("layout", ["size": size.rawValue, "position": moved.rawValue,
                                "frame": [frame.minX, frame.minY, frame.width, frame.height]])
            }
            return
        }
        if args[0] == "layout-virtual-b" {
            guard args.count == 3, let display = UInt32(args[2]), CGDisplayIsActive(display) != 0,
                  display != CGMainDisplayID(), let frame = rect(bWindow) else { exit(4) }
            let bounds = CGDisplayBounds(display)
            guard position(bWindow, CGPoint(x: bounds.minX + 10, y: bounds.minY + 35)) == .success else { exit(4) }
            try? await Task.sleep(for: .milliseconds(300))
            guard let actual = rect(bWindow), bounds.contains(actual), actual.size == frame.size else { exit(4) }
            guard perform("AXRaise", aWindow) == .success else { exit(4) }
            return
        }
        let includeOffscreen = ["place-behind", "behind-ax", "behind-capture", "behind-restore", "mirror-panel"].contains(args[0])
        guard let a = pair.windowID(aWindow), let b = pair.windowID(bWindow, includeOffscreen: includeOffscreen), a != b else {
            emit("refused", ["reason": "AX to CG window mapping not unique"])
            exit(3)
        }
        switch args[0] {
        case "overlap":
            guard (6...8).contains(args.count), let display = UInt32(args[2]), let overlap = Double(args[3]),
                  (0...1).contains(overlap), ["covered", "exposed", "overlay"].contains(args[4]),
                  let seconds = Double(args[5]), (0...15).contains(seconds), CGPreflightScreenCaptureAccess(),
                  CGDisplayIsActive(display) != 0, display != CGMainDisplayID(),
                  pair.humanFocus(a, b), let initial = rect(bWindow) else { exit(4) }
            let bounds = CGDisplayBounds(display)
            let main = CGDisplayBounds(CGMainDisplayID())
            guard bounds.maxX == main.minX else { exit(4) }
            let count = args.count >= 7 ? Int(args[6]) ?? 0 : 1
            guard (1...3).contains(count) else { exit(4) }
            let targets = [bWindow] + (2..<(count + 1)).compactMap { pair.window(titleB + String($0)) }
            guard targets.count == count else { exit(4) }
            let before = skyWindowSpaces(UInt32(b)) ?? []
            var overlay: NSPanel?
            defer { overlay?.orderOut(nil) }
            if args[4] == "covered" {
                guard resize(aWindow, CGSize(width: initial.width + 80, height: initial.height + (count > 1 ? 160 : 80))) == .success,
                      position(aWindow, CGPoint(x: main.minX, y: bounds.minY + 35)) == .success else { exit(4) }
                try? await Task.sleep(for: .milliseconds(220))
            }
            let target = CGPoint(x: bounds.maxX - (initial.width * overlap).rounded(), y: bounds.minY + 90)
            let move = position(bWindow, target)
            try? await Task.sleep(for: .milliseconds(350))
            guard let actual = windowFrame(b, pid: pid, includeOffscreen: true),
                  let human = rect(aWindow) else { exit(4) }
            let virtual = actual.intersection(bounds)
            let visible = actual.intersection(main)
            let after = skyWindowSpaces(UInt32(b)) ?? []
            if args[4] == "overlay", !visible.isNull {
                let cover = NSPanel(contentRect: CGRect(x: visible.minX, y: main.maxY - visible.maxY,
                                                        width: visible.width, height: visible.height),
                                    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
                cover.backgroundColor = .black
                cover.level = .floating
                cover.ignoresMouseEvents = true
                cover.orderFrontRegardless()
                overlay = cover
                try? await Task.sleep(for: .milliseconds(120))
            }
            let overlayID = overlay?.windowNumber
            let overlayFrame = overlayID.flatMap { id in
                windows().first { $0[kCGWindowNumber as String] as? Int == id }.flatMap(cgRect)
            }
            let covered = !visible.isNull && (args[4] == "overlay"
                ? overlayFrame?.contains(visible) == true && topAmong([overlayID ?? -1, b]).first == overlayID
                : human.contains(visible) && topAmong([a, b]).first == a)
            emit("overlap-layout", ["wid": b, "status": move.rawValue, "requested": overlap,
                                    "virtualFraction": virtual.isNull ? 0 : virtual.width * virtual.height / (actual.width * actual.height),
                                    "spacesBefore": before, "spacesAfter": after, "covered": covered,
                                    "mainWidth": visible.isNull ? 0 : visible.width,
                                    "focus": pair.humanFocus(a, b)])
            guard move == .success, pair.humanFocus(a, b), !before.isEmpty, before == after else { exit(4) }
            var ids = [b]
            for (index, window) in targets.dropFirst().enumerated() {
                let y = target.y + Double((index + 1) * 20)
                let resizeStatus = resize(window, initial.size)
                try? await Task.sleep(for: .milliseconds(275))
                let placeStatus = position(window, CGPoint(x: main.minX + 100 + Double(index * 50), y: y))
                try? await Task.sleep(for: .milliseconds(200))
                guard let id = pair.windowID(window), let originalSpace = skyWindowSpaces(UInt32(id)), !originalSpace.isEmpty else {
                    let frame = rect(window) ?? .zero
                    emit("overlap-unmapped", ["index": index, "resize": resizeStatus.rawValue,
                                             "move": placeStatus.rawValue, "frame": [frame.minX, frame.minY, frame.width, frame.height]])
                    exit(4)
                }
                let moved = position(window, CGPoint(x: target.x, y: y))
                try? await Task.sleep(for: .milliseconds(350))
                guard let frame = windowFrame(id, pid: pid), let foreground = rect(aWindow) else { exit(4) }
                let obscured = foreground.contains(frame.intersection(main)) && topAmong([a, id]).first == a
                let newSpace = skyWindowSpaces(UInt32(id)) ?? []
                emit("overlap-layout", ["wid": id, "status": moved.rawValue, "covered": obscured, "spacesBefore": originalSpace,
                                       "spacesAfter": newSpace, "virtualFraction": frame.intersection(bounds).width / frame.width,
                                       "mainWidth": frame.intersection(main).width,
                                       "frame": [frame.minX, frame.minY, frame.width, frame.height], "focus": pair.humanFocus(a, id)])
                guard moved == .success, obscured, newSpace == originalSpace, frame.intersects(bounds),
                      pair.humanFocus(a, id) else { exit(4) }
                ids.append(id)
            }
            let buttons = targets.map { window in
                element(window, ["AXWebArea"]).flatMap { element($0, ["AXButton"], label: "Fixture increment") }
            }
            if args.count == 8 {
                emit("overlap-ready")
                let deadline = ProcessInfo.processInfo.systemUptime + 8
                while !FileManager.default.fileExists(atPath: args[7]) {
                    guard ProcessInfo.processInfo.systemUptime < deadline, pair.humanFocus(a, b) else { exit(4) }
                    try? await Task.sleep(for: .milliseconds(20))
                }
            }
            let start = ProcessInfo.processInfo.systemUptime
            var toggled = false
            repeat {
                if seconds > 0, !toggled, ProcessInfo.processInfo.systemUptime - start >= seconds / 2 {
                    for (id, button) in zip(ids, buttons) {
                        emit("overlap-press", ["wid": id, "status": button.map { perform("AXPress", $0).rawValue } ?? -1])
                    }
                    toggled = true
                }
                for id in ids { await captureFresh(pid, id, display, windowOnly: true) }
                var state = pair.state(a, b)
                state["allZ"] = topAmong([a] + ids)
                state["frames"] = ([a] + ids).map { id in
                    windowFrame(id, pid: pid).map { [$0.minX, $0.minY, $0.width, $0.height] } ?? []
                }
                state["spaces"] = ids.map { skyWindowSpaces(UInt32($0)) ?? [] }
                emit("overlap-state", state)
                if seconds > 0 { try? await Task.sleep(for: .milliseconds(450)) }
            } while ProcessInfo.processInfo.systemUptime - start <= seconds + 0.45 && seconds > 0
        case "sweep-move":
            guard args.count == 4, let display = UInt32(args[2]), display != CGMainDisplayID(),
                  CGDisplayIsActive(display) != 0, pair.humanFocus(a, b),
                  let initial = rect(bWindow), let human = rect(aWindow), human.contains(initial) else { exit(4) }
            let bounds = CGDisplayBounds(display)
            let method = args[3]
            let spaceOnly = ["space-only", "add-space"].contains(method)
            if spaceOnly {
                guard let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue(),
                      let destination = skyDisplaySpaces()?.first(where: {
                          ($0["display"] as? String)?.caseInsensitiveCompare(CFUUIDCreateString(nil, uuid) as String) == .orderedSame
                      })?["current"] as? UInt64,
                      let original = skyWindowSpaces(UInt32(b)), !original.isEmpty, !original.contains(destination),
                      let start = windowFrame(b, pid: pid, includeOffscreen: true) else { exit(4) }
                let issued = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
                let called = method == "add-space" ? skyAddToSpace(UInt32(b), destination) : skyMoveToSpace(UInt32(b), destination)
                try? await Task.sleep(for: .milliseconds(400))
                emit(method, [
                    "called": called, "destination": destination, "issued": issued, "beforeSpaces": original,
                    "spaces": skyWindowSpaces(UInt32(b)) ?? [], "aFocused": pair.humanFocus(a, b),
                    "bAXFocused": focusedWindow(pair.app).map { CFEqual($0, bWindow) } ?? false,
                    "frameUnchanged": windowFrame(b, pid: pid, includeOffscreen: true) == start,
                ])
                return
            }
            guard ["ax", "sls", "straddle", "pixel", "staged-ax", "staged-sls", "staged-cgs", "physical-pixel", "virtual-edge"].contains(method) else { exit(2) }
            let left = bounds.midX < human.midX
            if method == "virtual-edge" {
                for width in [1.0, initial.width * 0.25] {
                    let target = CGPoint(x: left ? bounds.minX - initial.width + width : bounds.maxX - width,
                                         y: max(bounds.minY + 40, min(initial.minY, bounds.maxY - initial.height)))
                    let issued = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
                    let status = position(bWindow, target)
                    try? await Task.sleep(for: .milliseconds(400))
                    guard let actual = windowFrame(b, pid: pid, includeOffscreen: true) else { exit(4) }
                    let overlap = actual.intersection(bounds)
                    emit("virtual-edge", [
                        "requestedWidth": width, "actualWidth": overlap.isNull ? 0 : overlap.width,
                        "issued": issued, "status": status.rawValue, "spaces": skyWindowSpaces(UInt32(b)) ?? [],
                        "aFocused": pair.humanFocus(a, b), "bAXFocused": focusedWindow(pair.app).map { CFEqual($0, bWindow) } ?? false,
                        "mainOverlap": !actual.intersection(CGDisplayBounds(CGMainDisplayID())).isEmpty,
                        "frame": [actual.minX, actual.minY, actual.width, actual.height],
                    ])
                    if status != .success || !pair.humanFocus(a, b) { break }
                }
                return
            }
            if method.hasPrefix("staged-") || method == "physical-pixel" {
                let symbol = method == "staged-sls" ? "SLSMoveWindow" : "CGSMoveWindow"
                for fraction in method == "physical-pixel" ? [1 - 1 / initial.width] : [0.25, 0.49, 0.51, 0.75, 1.0] {
                    let x = left ? bounds.maxX - initial.width * fraction
                                 : bounds.minX - initial.width * (1 - fraction)
                    let target = CGPoint(x: x.rounded(), y: initial.minY)
                    let issue = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
                    let status = method == "staged-ax" || method == "physical-pixel"
                        ? position(bWindow, target).rawValue
                        : skyMove(UInt32(b), target, symbol: symbol) ?? -1
                    try? await Task.sleep(for: .milliseconds(400))
                    guard let actual = windowFrame(b, pid: pid, includeOffscreen: true) else { exit(4) }
                    let overlap = actual.intersection(bounds)
                    emit("staged-park", [
                        "requested": fraction, "actual": overlap.isNull ? 0 : overlap.width * overlap.height / (actual.width * actual.height),
                        "status": status, "issued": issue, "spaces": skyWindowSpaces(UInt32(b)) ?? [],
                        "aFocused": pair.humanFocus(a, b), "bAXFocused": focusedWindow(pair.app).map { CFEqual($0, bWindow) } ?? false,
                        "frame": [actual.minX, actual.minY, actual.width, actual.height],
                    ])
                    if status != 0 || !pair.humanFocus(a, b) { break }
                }
                return
            }
            let x = method == "straddle" ? (left ? bounds.maxX - initial.width * 0.25 : bounds.minX - initial.width * 0.75)
                : bounds.minX + 10
            let target = CGPoint(x: method == "pixel" ? bounds.maxX - 1 : x, y: bounds.minY + 35)
            let spaces = skyWindowSpaces(UInt32(b)) ?? []
            let status = method == "sls" ? skyMove(UInt32(b), target, symbol: "SLSMoveWindow") ?? -1
                : position(bWindow, target).rawValue
            try? await Task.sleep(for: .milliseconds(350))
            guard let actual = windowFrame(b, pid: pid, includeOffscreen: true) else { exit(4) }
            let overlap = actual.intersection(bounds)
            let fraction = overlap.isNull ? 0 : overlap.width * overlap.height / (actual.width * actual.height)
            emit("sweep-move", ["status": status, "virtualFraction": fraction, "beforeSpaces": spaces,
                                "afterSpaces": skyWindowSpaces(UInt32(b)) ?? [], "aFocused": pair.humanFocus(a, b)])
        case "close-fixture-b":
            guard let button = ax(bWindow, "AXCloseButton"), CFGetTypeID(button) == AXUIElementGetTypeID(),
                  perform("AXPress", unsafeDowncast(button, to: AXUIElement.self)) == .success else { exit(4) }
        case "mirror-panel":
            guard (3...4).contains(args.count), args[2] == "\(b)", pair.humanFocus(a, b),
                  CGPreflightScreenCaptureAccess(), NSApplication.shared.setActivationPolicy(.accessory) else { exit(4) }
            let displayID = args.count == 4 ? UInt32(args[3]) : CGMainDisplayID()
            guard let displayID, CGDisplayIsActive(displayID) == 1, CGDisplayIsInMirrorSet(displayID) == 0,
                  let screen = NSScreen.screens.first(where: {
                      ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID
                  }) else { exit(4) }
            ChromeMirror(pair: pair, a: a, b: b, window: bWindow, screen: screen, displayID: displayID).launch()
        case "identify":
            guard let frame = rect(bWindow) else { exit(3) }
            emit("identified", ["a": a, "b": b, "targetPid": pid, "aFocused": pair.humanFocus(a, b),
                                "bFrame": [frame.minX, frame.minY, frame.width, frame.height]])
        case "restore", "behind-restore":
            guard args.count == 7, args[2] == "\(b)",
                  let desired = point(args[3...4]), let size = point(args[5...6]) else { exit(3) }
            let frame = CGRect(origin: desired, size: CGSize(width: size.x, height: size.y))
            guard restore(pair, b, bWindow, frame) else { exit(4) }
        case "place-behind":
            guard args.count == 3, ["occluded", "offscreen"].contains(args[2]),
                  args[2] == "occluded" || NSScreen.screens.count == 1,
                  let aFrame = rect(aWindow) else { exit(4) }
            if !pair.humanFocus(a, b), args[2] == "occluded", front() == pid {
                _ = perform("AXRaise", aWindow)
                try? await Task.sleep(for: .milliseconds(150))
            }
            guard pair.humanFocus(a, b) else {
                emit("behind-preflight", pair.state(a, b))
                exit(4)
            }
            let bounds = CGDisplayBounds(CGMainDisplayID())
            let occlude = args[2] == "occluded"
            let destination = occlude ? CGPoint(x: aFrame.minX + 20, y: aFrame.minY + 20)
                : CGPoint(x: bounds.maxX + 700, y: bounds.minY + 130)
            let status = position(bWindow, destination)
            var actual: CGRect?
            for _ in 0..<8 {
                usleep(60_000)
                if let frame = rect(bWindow), pair.windowID(bWindow, includeOffscreen: true) == b {
                    actual = frame
                    break
                }
            }
            guard let frame = actual else {
                let frame = rect(bWindow)
                let cg = windowFrame(b, pid: pid, includeOffscreen: true)
                emit("behind-unmapped", ["status": status.rawValue, "requested": [destination.x, destination.y],
                                         "axFrame": frame.map { [$0.minX, $0.minY, $0.width, $0.height] } ?? [],
                                         "cgFrame": cg.map { [$0.minX, $0.minY, $0.width, $0.height] } ?? []])
                exit(4)
            }
            let visible = frame.intersection(bounds)
            emit("behind-placement", ["status": status.rawValue, "aFocused": pair.humanFocus(a, b),
                                      "requested": [destination.x, destination.y],
                                      "frame": [frame.minX, frame.minY, frame.width, frame.height],
                                      "occluded": aFrame.contains(frame) && topAmong([a, b]).first == a,
                                      "visibleArea": visible.isNull ? 0 : visible.width * visible.height])
        case "behind-ax":
            guard args.count == 3, args[2] == "\(b)",
                  sequence(pair, a, b, bWindow, display: nil, requiresDisplay: false,
                           experimentActiveMove: false, includeOffscreen: true) else { exit(4) }
        case "behind-capture":
            guard args.count == 3, args[2] == "\(b)", CGPreflightScreenCaptureAccess() else { exit(4) }
            await captureBehind(pid, b)
        case "fresh-capture":
            guard args.count == 3, let display = UInt32(args[2]), CGPreflightScreenCaptureAccess() else { exit(4) }
            await captureFresh(pid, b, display == 0 ? CGMainDisplayID() : display)
        case "enable":
            guard args.count == 3 else { exit(2) }
            enable(pair, bWindow, args[2])
        case "watch", "move-watch":
            let watchMove = args[0] == "move-watch"
            guard args.count == 2 || (watchMove && args.count == 4 && Int32(args[2]) != nil && Int(args[3]) != nil) else { exit(2) }
            let otherPID = args.count == 4 ? Int32(args[2])! : nil
            let otherID = args.count == 4 ? Int(args[3])! : nil
            if let otherPID, let otherID, !labWindow(otherPID, otherID) { exit(3) }
            let deadline = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + 10_000_000_000
            while clock_gettime_nsec_np(CLOCK_UPTIME_RAW) < deadline {
                var state = pair.state(a, b)
                state["aFrame"] = rect(aWindow).map { [$0.minX, $0.minY, $0.width, $0.height] } ?? []
                if let otherPID, let otherID {
                    state["aFocused"] = fixtureAIsKey(otherPID, otherID, b)
                    state["z"] = topAmong([otherID, b])
                }
                if watchMove {
                    state["bAX"] = rect(bWindow).map { [$0.minX, $0.minY, $0.width, $0.height] } ?? []
                    state["bCG"] = windowFrame(b, pid: pid).map { [$0.minX, $0.minY, $0.width, $0.height] } ?? []
                }
                emit("watch", state)
                usleep(5_000)
            }
        case "tap":
            guard args.count == 3, ["tap-listen", "tap-rewrite"].contains(args[2]), CGPreflightListenEventAccess(),
                  tapKeys(pid: pid, window: b, rewrite: args[2] == "tap-rewrite") else { exit(4) }
        case "ime-select":
            guard args.count == 2, pair.humanFocus(a, b), let parent = inputSource(kotoeri) else { exit(4) }
            let enable = sourceEnabled(parent) ? noErr : TISEnableInputSource(parent)
            guard enable == noErr, let mode = inputSource(hiragana) else {
                emit("ime-select", ["enable": enable, "modeAvailable": false])
                exit(4)
            }
            let select = TISSelectInputSource(mode)
            if select == noErr { try? await Task.sleep(for: .milliseconds(700)) }
            let current = currentInputSource() ?? ""
            emit("ime-select", ["enable": enable, "select": select, "current": current,
                                "parentEnabled": sourceEnabled(parent)])
            guard select == noErr, current == hiragana else { exit(4) }
        case "ime-key":
            guard args.count == 3, ["compose", "confirm"].contains(args[2]), CGPreflightPostEventAccess(),
                  currentInputSource() == hiragana else { exit(4) }
            let source = CGEventSource(stateID: .privateState)
            let keys = args[2] == "compose" ? [kVK_ANSI_K, kVK_ANSI_A] : [kVK_Return]
            for code in keys {
                guard pair.humanFocus(a, b) else { emit("ime-key-refused", pair.state(a, b)); exit(4) }
                for down in [true, false] {
                    guard let event = CGEvent(keyboardEventSource: source, virtualKey: UInt16(code), keyDown: down) else { exit(4) }
                    event.flags = []
                    event.setIntegerValueField(.eventSourceUserData, value: humanTag)
                    if down { emit("ime-key", ["code": code, "phase": args[2]]) }
                    event.post(tap: .cghidEventTap)
                }
                usleep(100_000)
            }
        case "human":
            guard CGPreflightPostEventAccess(), args.count == 2 ||
                    (args.count == 4 && Int32(args[2]) != nil && Int(args[3]) != nil) else { exit(3) }
            let fixture = args.count == 4 ? (Int32(args[2])!, Int(args[3])!) : nil
            if let (externalPID, externalID) = fixture, !labWindow(externalPID, externalID) { exit(3) }
            let source = CGEventSource(stateID: .privateState)
            for i in 0..<48 {
                let isKey = fixture.map { fixtureAIsKey($0.0, $0.1, b) } ?? pair.humanFocus(a, b)
                guard isKey else {
                    var state = pair.state(a, b)
                    state["count"] = i
                    emit("human-stop", state)
                    exit(4)
                }
                for down in [true, false] {
                    guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { exit(3) }
                    event.flags = []
                    var letter: UniChar = 97
                    event.keyboardSetUnicodeString(stringLength: 1, unicodeString: &letter)
                    event.setIntegerValueField(.eventSourceUserData, value: humanTag)
                    event.post(tap: .cghidEventTap)
                    if down { emit("human-key", ["i": i]) }
                }
                usleep(55_000)
            }
            emit("human-end")
        case "buffer-human":
            guard args.count == 3, ["forced", "idle"].contains(args[2]), CGPreflightPostEventAccess() else { exit(3) }
            let source = CGEventSource(stateID: .privateState)
            for i in 0..<32 {
                if i == 8, args[2] == "idle" {
                    emit("human-gap")
                    usleep(1_250_000)
                }
                guard front() == pid else { exit(4) }
                for down in [true, false] {
                    guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { exit(3) }
                    var letter = UniChar(49 + (i % 6))
                    event.flags = []
                    event.keyboardSetUnicodeString(stringLength: 1, unicodeString: &letter)
                    event.setIntegerValueField(.eventSourceUserData, value: bufferedHumanTag)
                    if down { emit("human-key", ["i": i]) }
                    event.post(tap: .cghidEventTap)
                }
                usleep(45_000)
            }
            emit("human-end")
        case "buffer-keys":
            guard args.count == 3, ["forced", "idle", "forced-copy", "idle-copy"].contains(args[2]), pair.humanFocus(a, b),
                  let aWeb = element(aWindow, ["AXWebArea"]),
                  let aField = element(aWeb, ["AXTextField"], label: "Human draft"),
                  let bWeb = element(bWindow, ["AXWebArea"]),
                  let bField = element(bWeb, ["AXTextField"], label: "Fixture text") else {
                emit("buffer-refused", ["reason": "test windows or fields not ready"]); exit(4)
            }
            guard bufferKeys(pair, a, b, aWindow, bWindow, aField, bField,
                             idle: args[2].hasPrefix("idle"), copyReplay: args[2].hasSuffix("-copy")) else { exit(4) }
        case "space-move":
            guard args.count == 5, args[2] == "\(b)", let display = UInt32(args[3]),
                  display != CGMainDisplayID(), CGDisplayIsActive(display) == 1,
                  CGDisplayIsInMirrorSet(display) == 0, ["jump", "step", "preassign"].contains(args[4]),
                  let original = rect(bWindow), pair.humanFocus(a, b),
                  let start = skyWindowSpaces(UInt32(b)), start.count == 1,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue(),
                  let displayUUID = CFUUIDCreateString(nil, uuid) as String?,
                  let displays = skyDisplaySpaces(), let source = start.first else { exit(4) }
            let separate = NSScreen.screensHaveSeparateSpaces
            let target = displays.first { ($0["display"] as? String)?.caseInsensitiveCompare(displayUUID) == .orderedSame }?["current"] as? UInt64
            guard !separate || target != nil else { exit(4) }
            let bounds = CGDisplayBounds(display)
            let destination = CGPoint(x: bounds.midX - original.width / 2, y: bounds.minY + 45)
            func snapshot(_ stage: String, status: Int32 = 0) {
                var state = pair.state(a, b)
                state["stage"] = stage
                state["status"] = status
                state["aSpaces"] = skyWindowSpaces(UInt32(a))
                state["bSpaces"] = skyWindowSpaces(UInt32(b))
                state["bFrame"] = windowFrame(b, pid: pid, includeOffscreen: true)
                    .map { [$0.minX, $0.minY, $0.width, $0.height] }
                emit("space-move", state)
            }
            snapshot("start")
            if args[4] == "preassign" {
                guard separate, let target, target != 0, target != source,
                      skyMoveToSpace(UInt32(b), target) else { exit(4) }
                usleep(200_000)
                snapshot("preassign")
            }
            let steps = args[4] == "step" ? 12 : 1
            func sameTarget() -> Bool {
                front() == pid && windowFrame(b, pid: pid, includeOffscreen: true) != nil
                    && pair.window(titleB).map { CFEqual($0, bWindow) } == true
            }
            for i in 1...steps {
                guard sameTarget() else { break }
                let ratio = Double(i) / Double(steps)
                let point = CGPoint(x: round(original.minX + (destination.x - original.minX) * ratio),
                                    y: round(original.minY + (destination.y - original.minY) * ratio))
                let status = position(bWindow, point)
                usleep(80_000)
                snapshot("step-\(i)", status: status.rawValue)
            }
            usleep(200_000)
            snapshot("settled")
            if sameTarget() {
                if args[4] == "preassign", skyWindowSpaces(UInt32(b)) == target.map({ [$0] }) {
                    _ = skyMoveToSpace(UInt32(b), source)
                    usleep(200_000)
                }
                _ = restore(pair, b, bWindow, original)
            }
            snapshot("restored")
        case "move-probe":
            guard (5...6).contains(args.count), let destination = point(args[3...4]),
                  let original = rect(bWindow), pair.windowID(bWindow) == b else { exit(3) }
            let method = args[2]
            guard ["ax", "sl", "cgs", "display-only"].contains(method),
                  args.count == 5 || (["restore-focus", "restore-key", "enforce-focus"].contains(args[5])
                                      && pair.humanFocus(a, b)) else { exit(3) }
            func snapshot(_ name: String, _ status: Int32? = nil) {
                var state = pair.state(a, b)
                state["status"] = status ?? -1
                state["bAX"] = rect(bWindow).map { [$0.minX, $0.minY, $0.width, $0.height] } ?? []
                state["bCG"] = windowFrame(b, pid: pid).map { [$0.minX, $0.minY, $0.width, $0.height] } ?? []
                emit(name, state)
            }
            func move(_ target: CGPoint) -> Int32? {
                if method == "ax" { return position(bWindow, target).rawValue }
                if method == "display-only" { return 0 }
                return skyMove(UInt32(b), target, symbol: method == "sl" ? "SLSMoveWindow" : "CGSMoveWindow")
            }
            snapshot("move-probe-start")
            let status = move(destination)
            snapshot("move-probe-send", status)
            if args.last == "enforce-focus" {
                let deadline = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + 450_000_000
                while clock_gettime_nsec_np(CLOCK_UPTIME_RAW) < deadline, front() == pid {
                    if !pair.humanFocus(a, b) {
                        guard pair.windowID(aWindow) == a, pair.windowID(bWindow) == b else { break }
                        emit("focus-enforce-send", ["status": skyFocus(UInt32(a)) ?? -1])
                    }
                    usleep(10_000)
                }
            } else {
                if args.count == 6 {
                    usleep(160_000)
                    snapshot("focus-restore-send", skyFocus(UInt32(a), makeKey: args[5] == "restore-key"))
                }
                usleep(450_000)
            }
            snapshot("move-probe-settled", status)
            if method == "ax" {
                _ = restore(pair, b, bWindow, original)
            } else if method != "display-only", windowFrame(b, pid: pid) != original {
                snapshot("move-probe-restore", move(original.origin))
                usleep(400_000)
            }
            snapshot("move-probe-end", status)
        case "inputs":
            guard args.count == 3 else { exit(2) }
            let op = args[2]
            guard let web = element(bWindow, ["AXWebArea"]) else {
                emit("handoff", ["reason": "no Web AX tree", "hidAge": pair.age()])
                exit(4)
            }
            inputProbe(pair, a, b, web, op)
        case "key-control":
            guard args.count == 3, let web = element(bWindow, ["AXWebArea"]),
                  let field = element(web, ["AXTextField"], label: "Fixture text"),
                  let code = ["enter": UInt16(36), "tab": 48, "shortcut": 36][args[2]] else { exit(2) }
            emit("control-raise", ["status": perform("AXRaise", bWindow).rawValue])
            usleep(150_000)
            emit("control-field-focus", ["status": set("AXFocused", NSNumber(value: true), on: field).rawValue])
            usleep(100_000)
            let state = pair.state(a, b)
            emit("control-before", state)
            guard state["focusedWindow"] as? String == "B", front() == pid,
                  topAmong([a, b]).first == b else { exit(4) }
            guard postKey(pid, code: code, modifiers: args[2] == "shortcut" ? .maskCommand : [],
                          hid: true) else { exit(4) }
        case "takeover":
            guard (3...5).contains(args.count), args[2] == "\(b)" || args[2] == titleB,
                  args.count < 5 || args[4] == "--experiment-active-move" else {
                emit("refused", ["reason": "target must be the exact B fixture window ID or title"])
                exit(3)
            }
            guard sequence(pair, a, b, bWindow, display: args.count >= 4 ? UInt32(args[3]) : nil,
                           requiresDisplay: args.count >= 4, experimentActiveMove: args.count == 5) else { exit(4) }
        default: exit(2)
        }
    }

    private static func windowFrame(_ wid: Int, pid: pid_t, includeOffscreen: Bool = false) -> CGRect? {
        let candidates = includeOffscreen ?
            (CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []) : windows()
        return candidates.first { $0[kCGWindowNumber as String] as? Int == wid &&
            $0[kCGWindowOwnerPID as String] as? Int32 == pid }.flatMap(cgRect)
    }

    private static func captureFresh(_ pid: pid_t, _ b: Int, _ display: UInt32, windowOnly: Bool = false) async {
        do {
            let list = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
            guard let window = list.windows.first(where: { Int($0.windowID) == b && $0.owningApplication?.processID == pid }),
                  let screen = list.displays.first(where: { $0.displayID == display }),
                  windowOnly || screen.frame.intersects(window.frame) else { emit("fresh-error", ["reason": "target not on capture display"]); exit(4) }
            var filters = [("window", SCContentFilter(desktopIndependentWindow: window))]
            if !windowOnly { filters.append(("display", SCContentFilter(display: screen, including: [window]))) }
            for (mode, filter) in filters {
                let config = SCStreamConfiguration()
                config.showsCursor = false
                config.ignoreShadowsSingleWindow = true
                let region = mode == "display" ? screen.frame.intersection(window.frame) : window.frame
                if mode == "display" { config.sourceRect = region.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY) }
                config.width = Int(region.width)
                config.height = Int(region.height)
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                let marker = CGRect(x: 8, y: image.height - 30, width: 38, height: 18)
                let clock = CGRect(x: image.width - 116, y: image.height - 28, width: 108, height: 24)
                func hash(_ area: CGRect) -> String {
                    guard let crop = image.cropping(to: area),
                          let bitmap = CGContext(data: nil, width: crop.width, height: crop.height,
                                                 bitsPerComponent: 8, bytesPerRow: 0,
                                                 space: CGColorSpaceCreateDeviceRGB(),
                                                 bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
                          let bytes = bitmap.data else { return "missing" }
                    bitmap.draw(crop, in: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
                    return SHA256.hash(data: Data(bytes: bytes, count: bitmap.bytesPerRow * bitmap.height)).description
                }
                emit("fresh-capture", ["mode": mode, "marker": hash(marker), "clock": hash(clock),
                                       "width": image.width, "height": image.height, "wid": b])
            }
        } catch {
            emit("fresh-error", ["error": String(describing: error)])
            exit(4)
        }
    }

    private static func captureBehind(_ pid: pid_t, _ b: Int) async {
        for i in 0..<3 {
            do {
                let list = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
                guard let window = list.windows.first(where: { Int($0.windowID) == b && $0.owningApplication?.processID == pid }) else {
                    emit("behind-capture-missing", ["i": i]); continue
                }
                let config = SCStreamConfiguration()
                config.width = Int(window.frame.width)
                config.height = Int(window.frame.height)
                config.showsCursor = false
                config.ignoreShadowsSingleWindow = true
                let filter = SCContentFilter(desktopIndependentWindow: window)
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                let area = CGRect(x: image.width - 116, y: image.height - 28, width: 108, height: 24)
                let bytes = image.cropping(to: area).flatMap { cropped -> Data? in
                    guard let bitmap = CGContext(data: nil, width: cropped.width, height: cropped.height,
                                                 bitsPerComponent: 8, bytesPerRow: 0,
                                                 space: CGColorSpaceCreateDeviceRGB(),
                                                 bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
                    bitmap.draw(cropped, in: CGRect(x: 0, y: 0, width: cropped.width, height: cropped.height))
                    return bitmap.data.map { Data(bytes: $0, count: bitmap.bytesPerRow * bitmap.height) }
                }
                emit("behind-capture", ["i": i, "onScreen": window.isOnScreen,
                                        "frame": [window.frame.minX, window.frame.minY, window.frame.width, window.frame.height],
                                        "hash": bytes.map { SHA256.hash(data: $0).description } ?? "missing"])
            } catch {
                emit("behind-capture-error", ["i": i, "error": String(describing: error)])
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    private struct KeyBuffer {
        var holding = false
        var disabled = false
        var lastHuman: UInt64?
        var pending: [(CGEvent, UInt64)] = []
    }

    private static func bufferKeys(_ pair: ChromePair, _ a: Int, _ b: Int,
                                   _ aWindow: AXUIElement, _ bWindow: AXUIElement,
                                   _ aField: AXUIElement, _ bField: AXUIElement, idle: Bool, copyReplay: Bool) -> Bool {
        guard CGPreflightPostEventAccess(), CGPreflightListenEventAccess() else { return false }
        var buffer = KeyBuffer()
        return withUnsafeMutablePointer(to: &buffer) { ptr in
            let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
            guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                    eventsOfInterest: CGEventMask(mask), callback: { _, type, event, data in
                        let p = data!.assumingMemoryBound(to: KeyBuffer.self)
                        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                            p.pointee.disabled = true
                        }
                        if !p.pointee.disabled, event.getIntegerValueField(.eventSourceUserData) == bufferedHumanTag {
                            let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
                            p.pointee.lastHuman = now
                            if p.pointee.holding, let copy = event.copy() {
                                p.pointee.pending.append((copy, now))
                                return nil
                            }
                        }
                        return Unmanaged.passUnretained(event)
                    }, userInfo: ptr), let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
                emit("buffer-refused", ["reason": "session event tap unavailable"]); return false
            }
            let loop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(loop, source, .defaultMode)
            defer {
                CGEvent.tapEnable(tap: tap, enable: false)
                CFRunLoopRemoveSource(loop, source, .defaultMode)
                CFMachPortInvalidate(tap)
            }
            func pump(_ seconds: Double) { CFRunLoopRunInMode(.defaultMode, seconds, false) }
            @MainActor func stillTarget() -> Bool { front() == pair.pid }
            @MainActor func focus(_ window: AXUIElement, _ field: AXUIElement, _ wid: Int) {
                guard stillTarget(), pair.windowID(window) == wid else { return }
                let main = set("AXMain", NSNumber(value: true), on: window)
                let raise = perform("AXRaise", window)
                let focused = set("AXFocused", NSNumber(value: true), on: field)
                emit("flip-request", ["window": wid, "main": main.rawValue, "raise": raise.rawValue,
                                      "focused": focused.rawValue])
                pump(0.15)
            }
            emit("buffer-ready")
            let deadline = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + 2_000_000_000
            var age: UInt64?
            while stillTarget(), !ptr.pointee.disabled, clock_gettime_nsec_np(CLOCK_UPTIME_RAW) < deadline {
                pump(0.01)
                age = ptr.pointee.lastHuman.map { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - $0 }
                if let age, idle ? age >= 180_000_000 : age < 25_000_000 { break }
            }
            guard !ptr.pointee.disabled, let age, idle ? age >= 180_000_000 : age < 25_000_000,
                  pair.humanFocus(a, b) else {
                emit("buffer-refused", ["reason": "requested input timing or focus unavailable"]); return false
            }
            ptr.pointee.holding = true
            emit("buffer-start", ["humanAgeMs": Double(age) / 1e6])
            focus(bWindow, bField, b)
            let bState = pair.state(a, b)
            emit("buffer-b", bState)
            var posted = false
            if !ptr.pointee.disabled, stillTarget(), bState["focusedWindow"] as? String == "B",
               topAmong([a, b]).first == b {
                posted = [UInt16(26), 28, 25].allSatisfy { postKey(pair.pid, code: $0) }
                pump(0.12)
            }
            focus(aWindow, aField, a)
            let restored = pair.humanFocus(a, b)
            let pending = ptr.pointee.pending
            ptr.pointee.holding = false
            var maxDelay: UInt64 = 0
            var replayed = 0
            let replaySource = CGEventSource(stateID: .privateState)
            if restored, !ptr.pointee.disabled {
                for (original, held) in pending {
                    guard stillTarget() else { break }
                    let event: CGEvent
                    if copyReplay {
                        event = original
                    } else {
                        var length = 0
                        var letter: UniChar = 0
                        original.keyboardGetUnicodeString(maxStringLength: 1, actualStringLength: &length, unicodeString: &letter)
                        guard length == 1, (49...54).contains(letter),
                              let rebuilt = CGEvent(keyboardEventSource: replaySource, virtualKey: 0,
                                                    keyDown: original.type == .keyDown) else { break }
                        rebuilt.flags = []
                        rebuilt.keyboardSetUnicodeString(stringLength: 1, unicodeString: &letter)
                        event = rebuilt
                    }
                    event.setIntegerValueField(.eventSourceUserData, value: replayHumanTag)
                    event.post(tap: .cghidEventTap)
                    if event.type == .keyDown {
                        replayed += 1
                        maxDelay = max(maxDelay, clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - held)
                    }
                }
            }
            emit("buffer-end", ["posted": posted, "restored": restored, "disabled": ptr.pointee.disabled,
                                "copyReplay": copyReplay,
                                "heldDown": pending.filter { $0.0.type == .keyDown }.count, "replayedDown": replayed,
                                "maxQueueMs": Double(maxDelay) / 1e6])
            return posted && restored && !ptr.pointee.disabled && replayed == pending.filter { $0.0.type == .keyDown }.count
        }
    }

    private static func postKey(_ pid: pid_t, code: UInt16,
                                modifiers: CGEventFlags = [], fields: Int? = nil, hid: Bool = false) -> Bool {
        guard CGPreflightPostEventAccess() else { return false }
        let source = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return false }
            e.flags = modifiers
            e.setIntegerValueField(.eventSourceUserData, value: agentTag)
            if let fields {
                e.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(pid))
                e.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(fields))
                e.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(fields))
            }
            if hid {
                guard front() == pid else { return false }
                e.post(tap: .cghidEventTap)
            } else {
                e.postToPid(pid)
            }
        }
        return true
    }

    private static func fixtureAIsKey(_ pid: pid_t, _ a: Int, _ b: Int) -> Bool {
        guard front() == pid, topAmong([a, b]).first == a else { return false }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        return focusedWindow(app).flatMap { attr("AXTitle", of: $0) } == "A"
    }

    private static func restore(_ pair: ChromePair, _ b: Int, _ window: AXUIElement, _ original: CGRect) -> Bool {
        let status = position(window, original.origin)
        usleep(330_000)
        if rect(window)?.size != original.size {
            _ = resize(window, original.size)
            usleep(330_000)
            _ = position(window, original.origin)
            usleep(330_000)
        }
        let restored = rect(window) == original && pair.windowID(window) == b
        let frame = rect(window) ?? .zero
        emit("takeover-restore", ["status": status.rawValue, "restored": restored,
                                  "frame": [frame.minX, frame.minY, frame.width, frame.height]])
        return restored
    }

    private static func sequence(_ pair: ChromePair, _ a: Int, _ b: Int, _ window: AXUIElement,
                                 display: UInt32?, requiresDisplay: Bool, experimentActiveMove: Bool,
                                 includeOffscreen: Bool = false) -> Bool {
        let deadline = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + 4_000_000_000
        func handoff(_ reason: String) -> Bool {
            emit("handoff", ["reason": reason, "hidAge": pair.age()])
            return false
        }
        guard pair.humanFocus(a, b) else { return handoff("A must remain the focused window") }
        guard let web = element(window, ["AXWebArea"]),
              let click = element(web, ["AXButton"], label: "Fixture increment"), actions(click).contains("AXPress"),
              let scroll = element(web, ["AXButton"], label: "Fixture scroll destination"),
              actions(scroll).contains("AXScrollToVisible"),
              let input = element(web, ["AXTextField"], label: "Fixture text"), settable("AXValue", input)
        else { return handoff("B has no supported AX click, scroll and text route; no HID fallback") }
        var original: CGRect?
        var okay = true
        func valid() -> Bool {
            let focus = pair.humanFocus(a, b)
            let mapped = pair.windowID(window, includeOffscreen: includeOffscreen)
            let inTime = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) < deadline
            if !(focus && mapped == b && inTime) {
                emit("guard-failed", ["aFocused": focus, "mappedB": mapped ?? -1, "inTime": inTime,
                                      "bInWindowList": topAmong([b]) == [b]])
            }
            return focus && mapped == b && inTime
        }
        emit("takeover-start", ["b": b, "hidAge": pair.age(), "virtual": requiresDisplay])
        let operations: [(String, () -> AXError)] = [
            ("click", { perform("AXPress", click) }),
            ("text", { set("AXValue", targetText as CFString, on: input) }),
            ("scroll", { perform("AXScrollToVisible", scroll) }),
        ]
        if requiresDisplay {
            guard experimentActiveMove || pair.age() >= 0.5 else {
                return handoff("recent HID activity; leave B in place or ask for handoff")
            }
            guard let display, CGDisplayIsActive(display) != 0, CGDisplayIsMain(display) == 0,
                  CGDisplayIsInMirrorSet(display) == 0, let frame = rect(window),
                  valid(), settable("AXPosition", window) else { return handoff("invalid virtual display or target") }
            original = frame
            let bounds = CGDisplayBounds(display)
            let destination = CGPoint(x: bounds.midX - frame.width / 2, y: bounds.minY + 45)
            emit("takeover-move-start", ["from": [frame.minX, frame.minY, frame.width, frame.height]])
            let status = position(window, destination)
            usleep(330_000)
            let moved = rect(window).map { bounds.contains($0) && $0.origin != frame.origin } == true
            emit("takeover-move", ["status": status.rawValue, "moved": moved, "did": display,
                                  "from": [frame.minX, frame.minY], "to": [destination.x, destination.y]])
            okay = status == .success && moved
            if !okay { _ = handoff("could not verify B moved onto temporary display") }
        }
        if okay {
            for (op, action) in operations {
                guard valid() else { okay = handoff("A focus, B identity or deadline changed"); break }
                let status = action()
                emit("takeover-step", ["op": op, "status": status.rawValue])
                guard status == .success else { okay = handoff("AX operation refused"); break }
                usleep(100_000)
            }
        }
        if let original {
            let restored = restore(pair, b, window, original)
            okay = okay && restored
        }
        guard valid() else { return handoff("postcondition changed") }
        emit("takeover-end", pair.state(a, b))
        return okay
    }

    private static func inputProbe(_ pair: ChromePair, _ a: Int, _ b: Int, _ web: AXUIElement, _ op: String) {
        guard pair.humanFocus(a, b) else { emit("handoff", ["reason": "A is not unchanged"]); exit(4) }
        emit("input-start", ["op": op, "hidAge": pair.age(), "a": a, "b": b])
        switch op {
        case "focused-selection", "editable-value":
            let selection = op == "focused-selection"
            let label = selection ? "Fixture controlled" : "Fixture editable"
            let expected = selection ? "st#art" : "head|#tail"
            guard let field = element(web, ["AXTextField", "AXTextArea"], label: label) else { exit(4) }
            if selection {
                let focused = set("AXFocused", kCFBooleanTrue, on: field)
                emit("input-step", ["label": label, "attribute": "AXFocused", "status": focused.rawValue])
                guard focused == .success, pair.humanFocus(a, b) else { exit(4) }
                var caret = CFRange(location: 2, length: 0)
                guard let value = AXValueCreate(.cfRange, &caret) else { exit(4) }
                let range = set("AXSelectedTextRange", value, on: field)
                emit("input-step", ["label": label, "attribute": "AXSelectedTextRange", "status": range.rawValue])
                guard range == .success, pair.humanFocus(a, b) else { exit(4) }
            }
            let attribute = selection ? "AXSelectedText" : "AXValue"
            let status = set(attribute, (selection ? "#" : expected) as CFString, on: field)
            emit("input-step", ["label": label, "attribute": attribute, "status": status.rawValue])
            emit("input-value", ["label": label, "matches": attr("AXValue", of: field) == expected])
            guard status == .success, pair.humanFocus(a, b) else { exit(4) }
        case "ax", "focus", "selection":
            let candidates = [("Fixture text", targetText), ("Fixture controlled", "sample9"),
                              ("Fixture caret", "head|#tail"), ("Fixture editable", "head|#tail")]
            for (label, desired) in candidates {
                guard let field = element(web, ["AXTextField", "AXTextArea"], label: label) else {
                    emit("field-missing", ["label": label]); continue
                }
                let attributes = ["AXValue", "AXSelectedText", "AXSelectedTextRange", "AXFocused"]
                emit("field", ["label": label, "actions": actions(field),
                               "settable": attributes.filter { settable($0, field) }])
                if op == "focus" {
                    let status = set("AXFocused", NSNumber(value: true), on: field).rawValue
                    emit("input-step", ["label": label, "attribute": "AXFocused", "status": status])
                    break
                }
                if op == "selection", label == "Fixture caret" || label == "Fixture editable" {
                    var range = CFRange(location: 5, length: 0)
                    if let value = AXValueCreate(.cfRange, &range) {
                        emit("input-step", ["label": label, "attribute": "AXSelectedTextRange",
                                            "status": set("AXSelectedTextRange", value, on: field).rawValue])
                    }
                    emit("input-step", ["label": label, "attribute": "AXSelectedText",
                                        "status": set("AXSelectedText", "#" as CFString, on: field).rawValue])
                    emit("input-value", ["label": label, "matches": attr("AXValue", of: field) == desired])
                } else if op == "ax" {
                    emit("input-step", ["label": label, "attribute": "AXValue",
                                        "status": set("AXValue", desired as CFString, on: field).rawValue])
                    emit("input-value", ["label": label, "matches": attr("AXValue", of: field) == desired])
                }
            }
        case "scroll", "press", "confirm":
            let label = op == "scroll" ? "Fixture scroll destination" : "Fixture increment"
            guard let button = element(web, ["AXButton"], label: label) else { exit(4) }
            let action = ["scroll": "AXScrollToVisible", "press": "AXPress", "confirm": "AXConfirm"][op] ?? ""
            emit("input-step", ["action": action, "actions": actions(button), "status": perform(action, button).rawValue])
        case "cua", "cua-no-focus", "cua-no-primer":
            guard let button = element(web, ["AXButton"], label: "Fixture increment"), let frame = rect(button),
                  !frame.isEmpty, let window = pair.window(titleB), let bounds = rect(window),
                  bounds.contains(frame) else { exit(4) }
            guard cuaClick(pair.pid, UInt32(b), CGPoint(x: frame.midX, y: frame.midY), bounds.origin,
                           focus: op != "cua-no-focus", primer: op != "cua-no-primer") else { exit(4) }
        case "ax-japanese":
            guard let field = element(web, ["AXTextField"], label: "Fixture text"), settable("AXValue", field) else { exit(4) }
            emit("input-step", ["op": op, "status": set("AXValue", "にほんご比較" as CFString, on: field).rawValue])
        case "ax-parameters":
            guard let field = element(web, ["AXTextField"], label: "Fixture text") else { exit(4) }
            for (name, node) in [("web", web), ("field", field)] {
                var attributes: CFArray?
                let status = AXUIElementCopyParameterizedAttributeNames(node, &attributes)
                emit("input-step", ["node": name, "status": status.rawValue, "attributes": attributes as? [String] ?? []])
            }
        case "ax-replace":
            guard let field = element(web, ["AXTextField"], label: "Fixture text") else { exit(4) }
            var range = CFRange(location: 0, length: 0)
            guard let value = AXValueCreate(.cfRange, &range) else { exit(4) }
            let parameter = ["AXReplacementRange": value, "AXReplacementText": "sample1"] as CFDictionary
            var result: CFTypeRef?
            let status = AXUIElementCopyParameterizedAttributeValue(field, "AXReplaceRangeWithText" as CFString,
                                                                    parameter, &result)
            emit("input-step", ["op": op, "status": status.rawValue, "value": attr("AXValue", of: field) ?? ""])
        case "ax-link", "ax-link-local", "ax-link-unfocus", "ax-link-menu", "ax-link-web":
            let label = ["ax-link-local", "ax-link-web"].contains(op) ? "Fixture same tab" : "Fixture new tab"
            guard let link = element(web, ["AXLink"], label: label) else { exit(4) }
            if op == "ax-link-unfocus" {
                let status = set("AXFocused", kCFBooleanFalse, on: link)
                emit("link-unfocus", ["status": status.rawValue])
                guard status == .success, pair.humanFocus(a, b) else { exit(4) }
            }
            if op == "ax-link-web" {
                emit("web-action-inventory", ["actions": actions(web), "linkFocusSettable": settable("AXFocused", link)])
                guard actions(web).contains("AXPress"), settable("AXFocused", link),
                      set("AXFocused", kCFBooleanTrue, on: link) == .success,
                      pair.humanFocus(a, b) else { return }
                emit("input-step", ["op": op, "status": perform("AXPress", web).rawValue])
                return
            }
            let action = op == "ax-link-menu" ? "AXShowMenu" : "AXPress"
            emit("input-step", ["op": op, "actions": actions(link), "status": perform(action, link).rawValue])
        case "ax-omnibox-inventory", "ax-omnibox-go":
            guard let window = pair.window(titleB),
                  let field = element(window, ["AXTextField"], label: "Address and search bar") else { exit(4) }
            emit("input-step", ["op": op, "settable": settable("AXValue", field), "actions": actions(field)])
            if op == "ax-omnibox-go" {
                guard let link = element(web, ["AXLink"], label: "Fixture same tab"),
                      let destination = ax(link, "AXURL") else { exit(4) }
                let url = (destination as? URL)?.absoluteString ?? destination as? String
                guard let url, let host = URL(string: url)?.host, ["127.0.0.1", "localhost"].contains(host) else { exit(4) }
                let status = set("AXValue", url as CFString, on: field)
                emit("input-step", ["op": op, "status": status.rawValue, "readback": attr("AXValue", of: field) == url])
                guard status == .success, pair.humanFocus(a, b) else { return }
                if actions(field).contains("AXConfirm") {
                    emit("input-step", ["op": op, "status": perform("AXConfirm", field).rawValue])
                } else if let go = element(window, ["AXButton"], label: "Go"), actions(go).contains("AXPress") {
                    emit("input-step", ["op": op, "status": perform("AXPress", go).rawValue])
                } else {
                    emit("no-omnibox-go", ["actions": actions(field)])
                }
            }
        case "ax-history-back":
            guard let window = pair.window(titleB), let back = element(window, ["AXButton"], label: "Back") else { exit(4) }
            let enabled = (ax(back, "AXEnabled") as? Bool) == true
            emit("history-inventory", ["enabled": enabled, "actions": actions(back)])
            if enabled, actions(back).contains("AXPress") {
                emit("input-step", ["op": op, "status": perform("AXPress", back).rawValue])
            }
        case "submit", "field-confirm", "tab-focus":
            let label = ["submit": "Fixture submit", "field-confirm": "Fixture text", "tab-focus": "Fixture controlled"][op]!
            guard let target = element(web, op == "submit" ? ["AXButton"] : ["AXTextField"], label: label) else { exit(4) }
            let status: AXError
            if op == "tab-focus" { status = set("AXFocused", NSNumber(value: true), on: target) }
            else { status = perform(op == "submit" ? "AXPress" : "AXConfirm", target) }
            emit("input-step", ["op": op, "status": status.rawValue])
        case "key-fields", "key", "focus-key", "make-key", "enter", "tab", "shortcut":
            if op == "focus-key" || op == "make-key" {
                guard let status = skyFocus(UInt32(b), makeKey: op == "make-key") else { exit(4) }
                emit("synthetic-focus-send", ["status": status])
                guard status == 0 else { exit(4) }
                usleep(50_000)
                emit("synthetic-focus-settle", pair.state(a, b))
                guard front() == pair.pid else { exit(4) }
            }
            let code: UInt16 = ["enter": 36, "tab": 48, "shortcut": 36][op] ?? 26
            guard postKey(pair.pid, code: code, modifiers: op == "shortcut" ? .maskCommand : [],
                          fields: op == "key-fields" ? b : nil) else { exit(3) }
            emit("input-step", ["op": op, "status": "posted"])
        default: exit(2)
        }
        emit("input-end", pair.state(a, b))
    }
}

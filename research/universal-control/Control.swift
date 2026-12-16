import AppKit
import ApplicationServices
import CoreServices
import Darwin
import ImageIO

struct Target: Codable {
    let pid: pid_t
    let windowID: CGWindowID
}

struct Selector: Codable {
    var role: String? = nil
    var name: String? = nil
    var x: Double? = nil
    var y: Double? = nil
}

struct Selection: Codable, Equatable {
    let location: Int
    let length: Int
}

struct Expectation: Codable {
    let element: Selector
    let value: String
}

enum Operation: String, Codable {
    case inspect, click, replaceText, selectText, replaceSelectedText, replaceRangeWithText
    case editText, retargetInactive, replaceDocumentText, renameFile
    case increment, decrement, scrollToVisible, pressMenuItem, drag, shortcut, newWindow
    case doubleClick, rightClick, hover, composeText, dragAndDrop, copy, paste, newTab, dialog
    case scroll, moveWindow, resizeWindow, setControlValue
    case coordinateHover, coordinateDrag

    var coordinate: Bool {
        self == .coordinateHover || self == .coordinateDrag
    }

    var unservedState: StateRequirement? {
        switch self {
        case .doubleClick: .virtualized([.pointer, .buttons, .clickSequence, .keyWindow])
        case .rightClick: .virtualized([.pointer, .buttons, .keyWindow, .tracking])
        case .hover: .virtualized([.pointer, .buttons, .tracking])
        case .composeText: .virtualized([.keyWindow, .responder, .composition])
        case .drag: .virtualized([.pointer, .buttons, .keyWindow, .tracking])
        case .dragAndDrop: .virtualized([.pointer, .buttons, .modifiers, .keyWindow, .tracking, .transfer])
        case .shortcut: .virtualized([.modifiers, .keyWindow, .responder])
        case .copy, .paste: .virtualized([.keyWindow, .responder, .transfer])
        case .newTab, .newWindow, .dialog: .unverifiedEquivalent
        case .coordinateHover, .coordinateDrag: nil
        default: nil
        }
    }
}

enum ReceiverState: String, Codable {
    case pointer, buttons, modifiers, clickSequence, keyWindow, responder, composition, tracking, transfer
}

enum StateRequirement {
    case virtualized([ReceiverState])
    case unverifiedEquivalent
}

struct Request: Codable {
    let target: Target
    let operation: Operation
    var id: UUID? = nil
    var element: Selector? = nil
    var text: String? = nil
    var selection: Selection? = nil
    var expect: Expectation? = nil
    var expectedText: String? = nil
    var filePath: String? = nil
    var menuItem: String? = nil
    var commandChar: String? = nil
    var commandModifiers: Int? = nil
    var value: Double? = nil
    var axis: String? = nil
    var step: Int? = nil
    var x: Double? = nil
    var y: Double? = nil
    var points: [CoordinatePoint]? = nil
}

struct CoordinatePoint: Codable {
    let x: Double
    let y: Double
}

struct Node: Codable {
    let role: String
    let name: String
    let actions: [String]
    let writable: [String]
    let rangeAttributes: [String]
    let x: Double?
    let y: Double?
}

enum Outcome: String, Codable {
    case inspected, refused, duplicate, observed, unknown, interference, alreadySatisfied
}

struct Result: Codable {
    let outcome: Outcome
    var reason: String? = nil
    var route: String? = nil
    var status: Int32? = nil
    var nodes: [Node]? = nil
    var frontPID: pid_t? = nil
    var focusChanged: Bool? = nil
    var focusNotification: Bool? = nil
    var cursorChanged: Bool? = nil
    var targetActivated: Bool? = nil
    var effectObserved: Bool? = nil
    var sharedButtonChanged: Bool? = nil
    var focusRecordsSent: Int? = nil
    var coordinateEventsSent: Int? = nil
    var stablePixels: Int? = nil
    var comparedPixels: Int? = nil
    var requiredReceiverState: [ReceiverState]? = nil
    var virtualizedReceiverAvailable: Bool? = nil
    var ime: String = "not observed by engine"
}

func read(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

func position(_ element: AXUIElement) -> CGRect? {
    guard let origin = read(element, "AXPosition"), let size = read(element, "AXSize"),
          CFGetTypeID(origin) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
    var point = CGPoint.zero
    var dimensions = CGSize.zero
    guard AXValueGetValue(origin as! AXValue, .cgPoint, &point),
          AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { return nil }
    return CGRect(origin: point, size: dimensions)
}

func role(_ element: AXUIElement) -> String { read(element, "AXRole") as? String ?? "" }

func writable(_ element: AXUIElement, _ attribute: String) -> Bool {
    var canSet = DarwinBoolean(false)
    return AXUIElementIsAttributeSettable(element, attribute as CFString, &canSet) == .success && canSet.boolValue
}

func actions(_ element: AXUIElement) -> [String] {
    var names: CFArray?
    guard AXUIElementCopyActionNames(element, &names) == .success else { return [] }
    return names as? [String] ?? []
}

func names(_ element: AXUIElement) -> [String] {
    ["AXIdentifier", "AXTitle", "AXDescription"].compactMap { read(element, $0) as? String }
}

func textValue(_ element: AXUIElement) -> String? {
    let value = read(element, "AXValue")
    return (value as? String) ?? (value as? NSNumber)?.stringValue
}

func selectionValue(_ element: AXUIElement) -> Selection? {
    guard let value = read(element, "AXSelectedTextRange"), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
    var range = CFRange()
    guard AXValueGetValue(value as! AXValue, .cfRange, &range) else { return nil }
    return Selection(location: range.location, length: range.length)
}

func rangeAttributes(_ element: AXUIElement) -> [String] {
    var names: CFArray?
    guard AXUIElementCopyParameterizedAttributeNames(element, &names) == .success else { return [] }
    return (names as? [String] ?? []).filter { $0 == "AXReplaceRange" || $0 == "AXReplaceRangeWithText" }
}

func textRange(_ selection: Selection, in text: String) -> Range<String.Index>? {
    guard selection.location >= 0, selection.length >= 0,
          selection.location <= text.utf16.count,
          selection.length <= text.utf16.count - selection.location else { return nil }
    return Range(NSRange(location: selection.location, length: selection.length), in: text)
}

func windowBounds(_ target: Target) -> CGRect? {
    let rows = CGWindowListCopyWindowInfo(.optionAll, 0) as? [[String: Any]] ?? []
    let owned = rows.compactMap { row -> (CGWindowID, CGRect)? in
        guard (row[kCGWindowOwnerPID as String] as? pid_t) == target.pid,
              (row[kCGWindowLayer as String] as? Int) == 0,
              let id = row[kCGWindowNumber as String] as? CGWindowID,
              let values = row[kCGWindowBounds as String] as? NSDictionary,
              let bounds = CGRect(dictionaryRepresentation: values) else { return nil }
        return (id, bounds)
    }
    guard let bounds = owned.first(where: { $0.0 == target.windowID })?.1,
          !owned.contains(where: { $0.0 != target.windowID && similarBounds($0.1, bounds) }) else { return nil }
    return bounds
}

func similarBounds(_ a: CGRect, _ b: CGRect) -> Bool {
    abs(a.minX - b.minX) <= 2 && abs(a.minY - b.minY) <= 2 &&
    abs(a.width - b.width) <= 2 && abs(a.height - b.height) <= 2
}

func uniqueWindow(_ target: Target, in app: AXUIElement) -> AXUIElement? {
    guard let bounds = windowBounds(target),
          let windows = read(app, "AXWindows") as? [AXUIElement] else { return nil }
    let matches = windows.filter { window in
        guard let rect = position(window) else { return false }
        return similarBounds(rect, bounds)
    }
    return matches.count == 1 ? matches.first : nil
}

func descendants(_ window: AXUIElement) -> [AXUIElement]? {
    var visited: Set<AXUIElement> = [window]
    var elements: [AXUIElement] = []
    var queue = [window]
    let deadline = ProcessInfo.processInfo.systemUptime + 1.5
    while let next = queue.popLast() {
        if visited.count > 512 || ProcessInfo.processInfo.systemUptime > deadline { return nil }
        if !CFEqual(next, window) {
            if role(next) == "AXWindow" { continue }
            elements.append(next)
        }
        for child in read(next, "AXChildren") as? [AXUIElement] ?? [] where visited.insert(child).inserted {
            queue.append(child)
        }
    }
    return elements
}

func elementAttribute(_ element: AXUIElement, _ name: String) -> AXUIElement? {
    guard let value = read(element, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
    return (value as! AXUIElement)
}

func menuCommand(_ root: AXUIElement, matching predicate: (AXUIElement) -> Bool) -> AXUIElement? {
    guard let elements = descendants(root) else { return nil }
    let matched = elements.filter { role($0) == "AXMenuItem" && predicate($0) }
    guard matched.count == 1, let item = matched.first,
          read(item, "AXEnabled") as? Bool == true, actions(item).contains("AXPress") else { return nil }
    return item
}

func windowIDs(_ pid: pid_t) -> Set<CGWindowID> {
    let rows = CGWindowListCopyWindowInfo(.optionAll, 0) as? [[String: Any]] ?? []
    return Set(rows.compactMap { row in
        guard row[kCGWindowOwnerPID as String] as? pid_t == pid,
              row[kCGWindowLayer as String] as? Int == 0 else { return nil }
        return row[kCGWindowNumber as String] as? CGWindowID
    })
}

func resolve(_ selector: Selector, in window: AXUIElement, nodes: [AXUIElement],
             hitAncestors: Bool = false, allowBoundsFallback: Bool = true,
             supports: (AXUIElement) -> Bool) -> AXUIElement? {
    guard selector.name != nil || selector.role != nil || selector.x != nil else { return nil }
    let point: CGPoint?
    switch (selector.x, selector.y) {
    case let (x?, y?) where x.isFinite && y.isFinite: point = CGPoint(x: x, y: y)
    case (nil, nil): point = nil
    default: return nil
    }
    func matches(_ element: AXUIElement) -> Bool {
        (selector.role == nil || selector.role == role(element)) &&
        (selector.name.map { names(element).contains($0) } ?? true) &&
        (read(element, "AXSubrole") as? String != "AXSecureTextField") && supports(element)
    }
    if let point {
        guard position(window)?.contains(point) == true else { return nil }
        func hit(in root: AXUIElement) -> AXUIElement? {
            var element: AXUIElement?
            guard AXUIElementCopyElementAtPosition(root, Float(point.x), Float(point.y), &element) == .success else {
                return nil
            }
            var visited = Set<AXUIElement>()
            while let candidate = element, visited.count < 64, visited.insert(candidate).inserted,
                  role(candidate) != "AXWindow", role(candidate) != "AXApplication" {
                if nodes.contains(candidate), matches(candidate) { return candidate }
                if !hitAncestors { return nil }
                element = elementAttribute(candidate, "AXParent")
            }
            return nil
        }
        if let element = hit(in: window) { return element }
        if hitAncestors {
            var pid: pid_t = 0
            if AXUIElementGetPid(window, &pid) == .success,
               let element = hit(in: AXUIElementCreateApplication(pid)) { return element }
        }
        if !allowBoundsFallback { return nil }
    }
    let candidates = nodes.filter { element in
        (point.map { position(element)?.contains($0) == true } ?? true) && matches(element)
    }
    return candidates.count == 1 ? candidates.first : nil
}

enum Action {
    case perform(String)
    case set(String, CFTypeRef)
    case parameterized(String, CFTypeRef)
    case appleEvent(String, NSAppleScript)

    var name: String {
        switch self {
        case let .perform(name), let .set(name, _), let .parameterized(name, _): name
        case let .appleEvent(name, _): name
        }
    }

    func send(to element: AXUIElement) -> Int32 {
        switch self {
        case let .perform(name): return AXUIElementPerformAction(element, name as CFString).rawValue
        case let .set(name, value): return AXUIElementSetAttributeValue(element, name as CFString, value).rawValue
        case let .parameterized(name, value): return sendParameterized(name, value, to: element).rawValue
        case let .appleEvent(_, script):
            var errors: NSDictionary?
            _ = script.executeAndReturnError(&errors)
            return errors == nil ? 0 : (errors?[NSAppleScript.errorNumber] as? NSNumber)?.int32Value ?? -1
        }
    }

    private func sendParameterized(_ name: String, _ value: CFTypeRef, to element: AXUIElement) -> AXError {
        var response: CFTypeRef?
        return AXUIElementCopyParameterizedAttributeValue(element, name as CFString, value, &response)
    }
}

func action(_ request: Request, for element: AXUIElement) -> Action? {
    guard read(element, "AXEnabled") as? Bool != false else { return nil }
    let name: String
    switch request.operation {
    case .inspect, .replaceDocumentText, .renameFile, .drag, .shortcut, .newWindow, .pressMenuItem,
         .doubleClick, .hover, .composeText, .dragAndDrop, .copy, .paste, .newTab, .dialog,
         .scroll, .moveWindow, .resizeWindow, .setControlValue, .coordinateHover, .coordinateDrag: return nil
    case .click:
        guard role(element) != "AXMenuItem",
              let supported = ["AXPress", "AXPick", "AXConfirm", "AXShowMenu"].first(where: actions(element).contains)
        else { return nil }
        return .perform(supported)
    case .rightClick: name = "AXShowMenu"
    case .retargetInactive:
        guard role(element) == "AXWindow", writable(element, "AXMain") else { return nil }
        return .set("AXMain", kCFBooleanTrue)
    case .increment: name = "AXIncrement"
    case .decrement: name = "AXDecrement"
    case .scrollToVisible: name = "AXScrollToVisible"
    case .replaceText:
        guard let text = request.text, ["AXTextField", "AXTextArea"].contains(role(element)),
              writable(element, "AXValue"), read(element, "AXValue") is String else { return nil }
        return .set("AXValue", text as CFString)
    case .selectText:
        guard let selection = request.selection, writable(element, "AXSelectedTextRange"),
              let text = read(element, "AXValue") as? String,
              textRange(selection, in: text) != nil
        else { return nil }
        var range = CFRange(location: selection.location, length: selection.length)
        guard let encoded = AXValueCreate(.cfRange, &range) else { return nil }
        return .set("AXSelectedTextRange", encoded)
    case .replaceSelectedText, .editText:
        guard let text = request.text, request.selection != nil,
              ["AXTextField", "AXTextArea"].contains(role(element)),
              writable(element, "AXSelectedText") else { return nil }
        return .set("AXSelectedText", text as CFString)
    case .replaceRangeWithText:
        let attribute = "AXReplaceRangeWithText"
        guard let text = request.text, let selection = request.selection,
              ["AXTextField", "AXTextArea"].contains(role(element)),
              rangeAttributes(element).contains(attribute) else { return nil }
        var range = CFRange(location: selection.location, length: selection.length)
        guard let encoded = AXValueCreate(.cfRange, &range) else { return nil }
        return .parameterized(attribute, ["AXReplacementRange": encoded, "AXReplacementText": text] as CFDictionary)
    }
    return actions(element).contains(name) ? .perform(name) : nil
}

func inactiveApp(_ pid: pid_t) -> Bool {
    NSRunningApplication(processIdentifier: pid)?.isActive == false &&
        NSWorkspace.shared.frontmostApplication?.processIdentifier != pid
}

struct SemanticAction {
    let element: AXUIElement
    let route: Action
    let verify: () -> Bool
}

func directMutation(_ request: Request, window: AXUIElement, nodes: [AXUIElement]) -> SemanticAction? {
    switch request.operation {
    case .moveWindow, .resizeWindow:
        let move = request.operation == .moveWindow
        let attribute = move ? "AXPosition" : "AXSize"
        guard let x = request.x, let y = request.y, x.isFinite, y.isFinite,
              move || (x > 0 && y > 0), writable(window, attribute) else { return nil }
        let encoded: AXValue?
        if move {
            var point = CGPoint(x: x, y: y)
            encoded = AXValueCreate(.cgPoint, &point)
        } else {
            var size = CGSize(width: x, height: y)
            encoded = AXValueCreate(.cgSize, &size)
        }
        guard let encoded else { return nil }
        return SemanticAction(element: window, route: .set(attribute, encoded)) {
            guard let bounds = windowBounds(request.target) else { return false }
            return move ? abs(bounds.minX - x) <= 1 && abs(bounds.minY - y) <= 1 :
                abs(bounds.width - x) <= 1 && abs(bounds.height - y) <= 1
        }
    case .scroll, .setControlValue:
        guard let selector = request.element else { return nil }
        let element: AXUIElement
        if request.operation == .scroll {
            let axis = request.axis ?? "vertical"
            guard ["vertical", "horizontal"].contains(axis),
                  let area = resolve(selector, in: window, nodes: nodes, hitAncestors: true, allowBoundsFallback: false, supports: {
                      role($0) == "AXScrollArea"
                  }),
                  let bar = elementAttribute(area, axis == "vertical" ? "AXVerticalScrollBar" : "AXHorizontalScrollBar"),
                  nodes.contains(bar), role(bar) == "AXScrollBar" else { return nil }
            element = bar
        } else {
            guard let control = resolve(selector, in: window, nodes: nodes, hitAncestors: true, supports: {
                ["AXSlider", "AXSplitter"].contains(role($0))
            }) else { return nil }
            element = control
        }
        guard read(element, "AXEnabled") as? Bool != false,
              let initial = read(element, "AXValue") as? Double else { return nil }
        if request.operation == .scroll, let step = request.step, request.value == nil {
            let name = step == 1 ? "AXIncrement" : "AXDecrement"
            guard [-1, 1].contains(step), actions(element).contains(name) else { return nil }
            return SemanticAction(element: element, route: .perform(name)) {
                guard let current = read(element, "AXValue") as? Double else { return false }
                return (current - initial) * Double(step) > 0
            }
        }
        guard request.step == nil, let value = request.value, value.isFinite,
              writable(element, "AXValue") else { return nil }
        let minimum = read(element, "AXMinValue") as? Double ?? (request.operation == .scroll ? 0 : .infinity)
        let maximum = read(element, "AXMaxValue") as? Double ?? (request.operation == .scroll ? 1 : -.infinity)
        guard (value >= minimum && value <= maximum) else { return nil }
        return SemanticAction(element: element, route: .set("AXValue", NSNumber(value: value))) {
            (read(element, "AXValue") as? Double).map { abs($0 - value) < 0.005 } == true
        }
    default: return nil
    }
}

func literal(_ value: String) -> String {
    "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
}

func objectModelAvailable(_ bundleID: String, pid: pid_t) -> Bool {
    guard NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).map(\.processIdentifier) == [pid] else {
        return false
    }
    let address = NSAppleEventDescriptor(processIdentifier: pid)
    return withExtendedLifetime(address) {
        guard let descriptor = address.aeDesc else { return false }
        return AEDeterminePermissionToAutomateTarget(descriptor, 0x636F7265, 0x67657464, false) == noErr &&
            AEDeterminePermissionToAutomateTarget(descriptor, 0x636F7265, 0x73657464, false) == noErr
    }
}

func documentTextAction(_ request: Request, window: AXUIElement) -> Action? {
    guard objectModelAvailable("com.apple.TextEdit", pid: request.target.pid),
          let title = read(window, "AXTitle") as? String, !title.isEmpty,
          let initial = request.expectedText, let replacement = request.text else { return nil }
    let script = NSAppleScript(source: """
    tell application id "com.apple.TextEdit"
        set candidates to every document whose name is \(literal(title))
        if (count of candidates) is not 1 then error "Document is missing or ambiguous"
        set doc to item 1 of candidates
        considering case
            if (text of doc as text) is not \(literal(initial)) then error "Document text changed"
        end considering
        set text of doc to \(literal(replacement))
    end tell
    """)
    guard let script, script.compileAndReturnError(nil) else { return nil }
    return .appleEvent("AppleEvents.document.text", script)
}

struct FileRename {
    let route: Action
    let before: () -> Bool
    let after: () -> Bool

    init?(_ request: Request, window: AXUIElement) {
        guard objectModelAvailable("com.apple.finder", pid: request.target.pid),
              let title = read(window, "AXTitle") as? String, !title.isEmpty,
              let path = request.filePath, path.hasPrefix("/"), !path.contains("\0"),
              let name = request.text, !name.isEmpty, name != ".", name != "..",
              !name.contains("/"), !name.contains(":"), !name.contains("\0") else { return nil }
        let source = URL(fileURLWithPath: path).standardizedFileURL
        let folder = source.deletingLastPathComponent().resolvingSymlinksInPath()
        guard source.deletingLastPathComponent().path == folder.path, source.lastPathComponent != name else { return nil }
        let destination = folder.appendingPathComponent(name)
        func identity(_ url: URL) -> NSObject? {
            guard let values = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.isRegularFileKey, .fileResourceIdentifierKey]),
                  values.isRegularFile == true else { return nil }
            return values.fileResourceIdentifier as? NSObject
        }
        func absent(_ url: URL) -> Bool {
            var info = stat()
            return lstat(url.path, &info) != 0 && errno == ENOENT
        }
        guard let inode = identity(source), absent(destination) else { return nil }
        let script = NSAppleScript(source: """
        tell application id "com.apple.finder"
            set candidates to every Finder window whose name is \(literal(title))
            if (count of candidates) is not 1 then error "Window is missing or ambiguous"
            set folderRef to target of item 1 of candidates as alias
            if POSIX path of folderRef is not \(literal(folder.path + "/")) then error "Window folder changed"
            if exists item \(literal(name)) of folderRef then error "Destination exists"
            set name of file \(literal(source.lastPathComponent)) of folderRef to \(literal(name))
        end tell
        """)
        guard let script, script.compileAndReturnError(nil) else { return nil }
        route = .appleEvent("AppleEvents.file.name", script)
        before = { identity(source) == inode && absent(destination) }
        after = { absent(source) && identity(destination) == inode }
    }
}

struct Focus {
    let pid: pid_t
    let window: CFTypeRef?
    let element: CFTypeRef?

    static func capture() -> Focus? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
        return Focus(pid: pid, window: read(app, "AXFocusedWindow"), element: read(app, "AXFocusedUIElement"))
    }

    func matches(_ other: Focus?) -> Bool {
        guard let other, other.pid == pid else { return false }
        return same(window, other.window) && same(element, other.element)
    }

    private func same(_ a: CFTypeRef?, _ b: CFTypeRef?) -> Bool {
        switch (a, b) {
        case let (a?, b?): CFEqual(a, b)
        case (nil, nil): true
        default: false
        }
    }
}

final class FocusWatch {
    private(set) var changed = false
    private(set) var available = false
    private var observer: AXObserver?

    init(pid: pid_t) {
        let app = AXUIElementCreateApplication(pid)
        let status = AXObserverCreate(pid, { _, _, _, context in
            guard let context else { return }
            Unmanaged<FocusWatch>.fromOpaque(context).takeUnretainedValue().changed = true
        }, &observer)
        guard status == .success, let observer else { return }
        let statuses = ["AXFocusedWindowChanged", "AXFocusedUIElementChanged"].map {
            AXObserverAddNotification(observer, app, $0 as CFString,
                                      Unmanaged.passUnretained(self).toOpaque())
        }
        available = statuses.allSatisfy { $0 == .success }
        CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .defaultMode)
    }

    deinit {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
    }
}

typealias ControlSkyPost = @convention(c) (pid_t, UnsafeMutableRawPointer) -> Void
typealias ControlSkyInteger = @convention(c) (UnsafeMutableRawPointer, UInt32, Int64) -> Void
typealias ControlSkyLocation = @convention(c) (UnsafeMutableRawPointer, Double, Double) -> Void
typealias ControlSkyRecord = @convention(c) (UnsafeRawPointer, UnsafePointer<UInt8>) -> Int32
typealias ControlSkyMain = @convention(c) () -> UInt32
typealias ControlSkyOwner = @convention(c) (UInt32, UInt32, UnsafeMutablePointer<UInt32>) -> Int32
typealias ControlSkyPSN = @convention(c) (UInt32, UnsafeMutableRawPointer) -> Int32
typealias ControlGetPSN = @convention(c) (pid_t, UnsafeMutableRawPointer) -> Int32

func controlSky<T>(_ name: String, _ type: T.Type) -> T? {
    guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",
                              RTLD_LAZY | RTLD_LOCAL),
          let symbol = dlsym(handle, name) else { return nil }
    return unsafeBitCast(symbol, to: type)
}

func controlPSN(pid: pid_t, window: CGWindowID) -> [UInt8]? {
    var psn = [UInt8](repeating: 0, count: 8)
    if let main: ControlSkyMain = controlSky("CGSMainConnectionID", ControlSkyMain.self),
       let owner: ControlSkyOwner = controlSky("SLSGetWindowOwner", ControlSkyOwner.self),
       let connection: ControlSkyPSN = controlSky("SLSGetConnectionPSN", ControlSkyPSN.self) {
        var ownerConnection: UInt32 = 0
        if owner(main(), window, &ownerConnection) == 0,
           ownerConnection != 0, connection(ownerConnection, &psn) == 0 { return psn }
    }
    guard let get: ControlGetPSN = controlSky("GetProcessForPID", ControlGetPSN.self),
          get(pid, &psn) == 0 else { return nil }
    return psn
}

func controlFocus(_ pid: pid_t, window: CGWindowID, kind: UInt8, subtype: UInt8) -> Bool {
    guard let post: ControlSkyRecord = controlSky("SLPSPostEventRecordTo", ControlSkyRecord.self),
          let psn = controlPSN(pid: pid, window: window) else { return false }
    var record = [UInt8](repeating: 0, count: 0xF8)
    record[0x04] = 0xF8
    record[0x08] = kind
    var little = UInt32(window).littleEndian
    withUnsafeBytes(of: &little) { record.replaceSubrange(0x3C..<0x40, with: $0) }
    if kind == 0x0D {
        record[0x8A] = subtype
    } else {
        record[0x3A] = 0x10
        record.replaceSubrange(0x20..<0x30, with: repeatElement(UInt8(0xFF), count: 16))
    }
    return psn.withUnsafeBytes { post($0.baseAddress!, record) == 0 }
}

struct WindowPixels {
    let width: Int
    let height: Int
    let values: [UInt32]

    func sharesLayout(with other: WindowPixels) -> Bool {
        width == other.width && height == other.height
    }
}

struct PixelBaseline {
    let frame: WindowPixels
    let stable: [Int]

    init?(_ first: WindowPixels, _ second: WindowPixels, _ third: WindowPixels) {
        guard first.sharesLayout(with: second), first.sharesLayout(with: third) else { return nil }
        let stable = first.values.indices.filter {
            first.values[$0] == second.values[$0] && first.values[$0] == third.values[$0]
        }
        guard stable.count >= first.values.count - first.values.count / 10 else { return nil }
        self.frame = first
        self.stable = stable
    }

    func compare(_ first: WindowPixels, _ second: WindowPixels) -> (changed: Bool, compared: Int)? {
        guard frame.sharesLayout(with: first), frame.sharesLayout(with: second) else { return nil }
        var compared = 0
        var changed = false
        for index in stable where first.values[index] == second.values[index] {
            compared += 1
            if first.values[index] != frame.values[index] { changed = true }
        }
        guard compared >= frame.values.count - frame.values.count / 10 else { return nil }
        return (changed, compared)
    }
}

func controlPixels(_ window: CGWindowID, sample: () -> Void) -> WindowPixels? {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    do { try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false,
                                                  attributes: [.posixPermissions: 0o700]) }
    catch { return nil }
    defer { try? FileManager.default.removeItem(at: path) }
    let file = path.appendingPathComponent("capture.png")
    let capture = Process()
    capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    capture.arguments = ["-x", "-o", "-l\(window)", file.path]
    capture.standardError = FileHandle.nullDevice
    do { try capture.run() } catch { return nil }
    let deadline = ProcessInfo.processInfo.systemUptime + 0.5
    while capture.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
        sample()
    }
    if capture.isRunning { capture.terminate(); return nil }
    guard capture.terminationStatus == 0, let source = CGImageSourceCreateWithURL(file as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
          image.width > 0, image.height > 0,
          let context = CGContext(data: nil, width: image.width, height: image.height,
                                  bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let data = context.data else { return nil }
    context.setBlendMode(.copy)
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let pixels = UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt32.self), count: image.width * image.height)
    return WindowPixels(width: image.width, height: image.height, values: Array(pixels))
}

func pointerOver(_ target: Target, at cursor: CGPoint) -> Bool {
    let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]] ?? []
    guard let row = rows.first(where: {
        guard $0[kCGWindowLayer as String] as? Int == 0,
              let raw = $0[kCGWindowBounds as String] as? NSDictionary,
              let bounds = CGRect(dictionaryRepresentation: raw) else { return false }
        return bounds.contains(cursor)
    }) else { return false }
    return row[kCGWindowNumber as String] as? CGWindowID == target.windowID &&
        row[kCGWindowOwnerPID as String] as? pid_t == target.pid
}

func controlCoordinate(_ event: CGEvent, pid: pid_t, window: CGWindowID,
                       location: CGPoint, delta: CGPoint, post: ControlSkyPost,
                       set: ControlSkyInteger, setLocation: ControlSkyLocation, mouseSubtype: Int64 = 0) {
    let raw = Unmanaged.passUnretained(event).toOpaque()
    setLocation(raw, location.x, location.y)
    set(raw, 1, 1)
    set(raw, 3, 0)
    set(raw, 7, mouseSubtype)
    set(raw, 40, Int64(pid))
    for field: UInt32 in [51, 52, 91, 92] { set(raw, field, Int64(window)) }
    set(raw, 101, 0x5043520E)
    event.setIntegerValueField(.mouseEventDeltaX, value: Int64(delta.x.rounded()))
    event.setIntegerValueField(.mouseEventDeltaY, value: Int64(delta.y.rounded()))
    post(pid, raw)
}

func runCoordinateRoute(_ request: Request, id: UUID, app: AXUIElement, window: AXUIElement,
                        focus: Focus, journal: URL) -> Result {
    func refuse(_ reason: String) -> Result {
        Result(outcome: .refused, reason: reason, route: "coordinate")
    }
    guard let bounds = windowBounds(request.target),
          let points = request.points, points.count >= 2, points.count <= 24,
          points.allSatisfy({ $0.x.isFinite && $0.y.isFinite &&
                              CGRect(origin: .zero, size: bounds.size).contains(CGPoint(x: $0.x, y: $0.y)) })
    else { return refuse("coordinate points are missing or outside the target window") }
    let target = request.target
    guard inactiveApp(target.pid), focus.element != nil,
          CGPreflightPostEventAccess(), CGPreflightScreenCaptureAccess(),
          let cursor = CGEvent(source: nil)?.location, pointerOver(target, at: cursor),
          !CGEventSource.buttonState(.combinedSessionState, button: .left),
          let source = CGEventSource(stateID: .privateState),
          let post: ControlSkyPost = controlSky("SLEventPostToPid", ControlSkyPost.self),
          let set: ControlSkyInteger = controlSky("SLEventSetIntegerValueField", ControlSkyInteger.self),
          let setLocation: ControlSkyLocation = controlSky("CGEventSetWindowLocation", ControlSkyLocation.self)
    else { return refuse("requires inactive target, pointer over target, focus, no held button, and capture/posting access") }
    let watch = FocusWatch(pid: focus.pid)
    guard watch.available else { return refuse("human focus notifications unavailable") }
    var focusChanged = false
    var cursorChanged = false
    var buttonChanged = false
    var targetActivated = false
    var records = 0
    var events = 0
    var stablePixels: Int?
    var comparedPixels: Int?
    func sample() {
        if !focus.matches(Focus.capture()) { focusChanged = true }
        if CGEvent(source: nil)?.location != cursor { cursorChanged = true }
        if CGEventSource.buttonState(.combinedSessionState, button: .left) { buttonChanged = true }
        if !inactiveApp(target.pid) { targetActivated = true }
    }
    func wait(_ seconds: Double) {
        let end = ProcessInfo.processInfo.systemUptime + seconds
        repeat {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.012))
            sample()
        } while ProcessInfo.processInfo.systemUptime < end
    }
    func sameWindow() -> Bool {
        guard windowBounds(target) == bounds, let current = uniqueWindow(target, in: app) else { return false }
        return CFEqual(current, window)
    }
    func continuous() -> Bool {
        sample()
        return !focusChanged && !watch.changed && !cursorChanged && !buttonChanged && !targetActivated
    }
    func ready() -> Bool { continuous() && sameWindow() && pointerOver(target, at: cursor) && continuous() }
    func result(_ outcome: Outcome, _ reason: String?, changed: Bool? = nil) -> Result {
        let interrupted = !continuous()
        return Result(outcome: interrupted && records > 0 ? .interference : outcome,
                      reason: reason, route: "coordinate", frontPID: focus.pid,
                      focusChanged: focusChanged, focusNotification: watch.changed,
                      cursorChanged: cursorChanged, targetActivated: targetActivated,
                      effectObserved: changed, sharedButtonChanged: buttonChanged,
                      focusRecordsSent: records, coordinateEventsSent: events,
                      stablePixels: stablePixels, comparedPixels: comparedPixels)
    }
    guard controlSky("SLPSPostEventRecordTo", ControlSkyRecord.self) != nil,
          controlPSN(pid: target.pid, window: target.windowID) != nil,
          controlPixels(target.windowID, sample: sample) != nil, ready() else {
        return refuse("target identity, continuity, priming or pixel capture unavailable")
    }
    switch claim(id, in: journal) {
    case .accepted: break
    case .duplicate: return Result(outcome: .duplicate, reason: "request already claimed; reconcile by observing",
                                    route: "coordinate")
    case .failed: return refuse("journal unavailable; not dispatched")
    }
    for (kind, subtype): (UInt8, UInt8) in [(0x0D, 1), (1, 0)] {
        guard ready() else {
            return result(records == 0 ? .refused : .unknown, "identity or continuity changed before priming record")
        }
        records += 1
        guard controlFocus(target.pid, window: target.windowID, kind: kind, subtype: subtype) else {
            return result(.unknown, "receiver priming record failed")
        }
        wait(kind == 0x0D ? 0.12 : 0.05)
    }
    func frames(_ count: Int) -> [WindowPixels]? {
        var frames: [WindowPixels] = []
        for index in 0..<count {
            if index > 0 { wait(0.09) }
            guard ready(), let frame = controlPixels(target.windowID, sample: sample), ready() else { return nil }
            frames.append(frame)
        }
        return frames
    }
    guard let before = frames(3), let baseline = PixelBaseline(before[0], before[1], before[2]) else {
        return result(.unknown, "no stable primed-only pixel region or continuity changed; gesture not sent")
    }
    stablePixels = baseline.stable.count
    let drag = request.operation == .coordinateDrag
    var previous = points[0]
    var last = points[0]
    var complete = true
    func send(_ type: CGEventType, _ point: CoordinatePoint) -> Bool {
        let screen = CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y)
        guard let event = CGEvent(mouseEventSource: source, mouseType: type,
                                  mouseCursorPosition: screen, mouseButton: .left) else { return false }
        event.flags = []
        event.setIntegerValueField(.mouseEventClickState, value: 1)
        event.setIntegerValueField(.mouseEventNumber, value: 17)
        event.setDoubleValueField(.mouseEventPressure, value: [.leftMouseDown, .leftMouseDragged].contains(type) ? 1 : 0)
        let delta = CGPoint(x: point.x.rounded() - previous.x.rounded(),
                            y: point.y.rounded() - previous.y.rounded())
        previous = point
        controlCoordinate(event, pid: request.target.pid, window: request.target.windowID,
                          location: CGPoint(x: point.x, y: point.y), delta: delta, post: post, set: set,
                          setLocation: setLocation)
        events += 1
        wait(0.034)
        return true
    }
    complete = ready() && send(.mouseMoved, points[0])
    let down = drag && complete && ready() && send(.leftMouseDown, points[0])
    if drag && !down { complete = false }
    for point in points.dropFirst() where complete {
        if ready() && send(drag ? .leftMouseDragged : .mouseMoved, point) { last = point }
        else { complete = false }
    }
    if down {
        let clear = ready()
        let released = sameWindow() && send(.leftMouseUp, last)
        complete = complete && clear && released
    }
    wait(0.35)
    guard let after = frames(2), let comparison = baseline.compare(after[0], after[1]) else {
        return result(.unknown, "no stable post-gesture pixel region or continuity changed")
    }
    comparedPixels = comparison.compared
    return result(complete && comparison.changed ? .observed : .unknown,
                  complete ? nil : "coordinate dispatch incomplete", changed: comparison.changed)
}

enum Claim {
    case accepted, duplicate, failed
}

func claim(_ id: UUID, in directory: URL) -> Claim {
    let fd = open(directory.appendingPathComponent(id.uuidString).path,
                  O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, S_IRUSR | S_IWUSR)
    guard fd >= 0 else { return errno == EEXIST ? .duplicate : .failed }
    defer { close(fd) }
    let directoryFD = open(directory.path, O_RDONLY | O_DIRECTORY)
    guard directoryFD >= 0 else { return .failed }
    defer { close(directoryFD) }
    return fsync(fd) == 0 && fsync(directoryFD) == 0 ? .accepted : .failed
}

func run(_ request: Request, journal: URL) -> Result {
    func refuse(_ reason: String) -> Result { Result(outcome: .refused, reason: reason) }
    if let id = request.id, FileManager.default.fileExists(atPath: journal.appendingPathComponent(id.uuidString).path) {
        return Result(outcome: .duplicate, reason: "request already claimed; reconcile by observing")
    }
    guard AXIsProcessTrusted() else { return refuse("Accessibility permission unavailable") }
    guard request.target.pid > 1, request.target.windowID != 0 else { return refuse("invalid target") }
    let app = AXUIElementCreateApplication(request.target.pid)
    AXUIElementSetMessagingTimeout(app, 0.15)
    guard let window = uniqueWindow(request.target, in: app) else { return refuse("no unambiguous CG/AX window match") }
    guard let nodes = descendants(window) else { return refuse("AX tree exceeded observation bound") }
    if request.operation == .inspect {
        return Result(outcome: .inspected, nodes: nodes.map { node in
            let point = position(node)
            let textRole = ["AXTextField", "AXTextArea"].contains(role(node))
            return Node(role: role(node), name: names(node).joined(separator: " | "), actions: actions(node),
                        writable: ["AXValue", "AXSelectedTextRange", "AXSelectedText"].filter { name in writable(node, name) },
                        rangeAttributes: textRole ? rangeAttributes(node) : [],
                        x: point.map { Double($0.midX) }, y: point.map { Double($0.midY) })
        })
    }
    guard let id = request.id else { return refuse("mutation requires an id") }
    if request.operation.coordinate {
        guard let focus = Focus.capture(), focus.window != nil,
              focus.pid != request.target.pid || !CFEqual(focus.window, window) else {
            return refuse("human focus unavailable or owns target window")
        }
        return runCoordinateRoute(request, id: id, app: app, window: window, focus: focus, journal: journal)
    }
    let appMenu = [.pressMenuItem, .newWindow, .shortcut].contains(request.operation)
    let direct = [.scroll, .setControlValue, .moveWindow, .resizeWindow].contains(request.operation)
    let contextMenu = request.operation == .rightClick
    func refuseState(_ states: [ReceiverState], _ reason: String) -> Result {
        Result(outcome: .refused, reason: reason, requiredReceiverState: states, virtualizedReceiverAvailable: false)
    }
    switch appMenu || contextMenu ? nil : request.operation.unservedState {
    case let .virtualized(states):
        let reason = request.operation == .drag
            ? "no verified first-mouse, key-policy, or virtualized drag receiver"
            : "no eligible verified virtualized-state receiver"
        return refuseState(states, reason)
    case .unverifiedEquivalent:
        return refuse("no verified window-scoped equivalent")
    case nil: break
    }
    let control: AXUIElement
    let route: Action
    var rename: FileRename?
    var semantic: SemanticAction?
    var menuPredicate: ((AXUIElement) -> Bool)?
    let initiallyInactive = inactiveApp(request.target.pid)
    if appMenu {
        guard initiallyInactive else { return refuse("application menu command requires an inactive target") }
        let predicate: (AXUIElement) -> Bool
        if request.operation == .shortcut {
            guard let char = request.commandChar, char.count == 1,
                  let modifiers = request.commandModifiers, (0...15).contains(modifiers) else {
                return refuse("shortcut requires an exact AX command character and modifier mask")
            }
            predicate = {
                (read($0, "AXMenuItemCmdChar") as? String)?.uppercased() == char.uppercased() &&
                    read($0, "AXMenuItemCmdModifiers") as? Int == modifiers
            }
        } else {
            guard let title = request.menuItem ?? request.element?.name, !title.isEmpty else {
                return refuse("application menu command requires an exact item title")
            }
            predicate = { read($0, "AXTitle") as? String == title }
        }
        menuPredicate = predicate
        guard let bar = elementAttribute(app, "AXMenuBar"), let item = menuCommand(bar, matching: predicate) else {
            if request.operation == .shortcut {
                return refuseState([.modifiers, .keyWindow, .responder], "no unique enabled AX shortcut command or verified key receiver")
            }
            return refuse("no unique enabled pressable application menu item")
        }
        control = item
        route = .perform("AXPress")
    } else if direct {
        guard let selected = directMutation(request, window: window, nodes: nodes) else {
            return refuse("missing or ambiguous semantic scroll, geometry, or numeric value capability")
        }
        semantic = selected
        control = selected.element
        route = selected.route
    } else if request.operation == .retargetInactive {
        guard inactiveApp(request.target.pid) else { return refuse("retarget requires an inactive application") }
        guard let selected = action(request, for: window) else { return refuse("window does not expose writable AXMain") }
        control = window
        route = selected
    } else if request.operation == .renameFile {
        guard let plan = FileRename(request, window: window) else {
            return refuse("no verified file adapter, file identity, or existing Automation permission")
        }
        rename = plan
        control = window
        route = plan.route
    } else {
        guard let selector = request.element else { return refuse("mutation requires a selector") }
        if request.operation == .replaceDocumentText {
            guard let selected = resolve(selector, in: window, nodes: nodes, supports: {
                role($0) == "AXTextArea" && textValue($0) != nil
            }), let adapter = documentTextAction(request, window: window) else {
                return refuse("no verified document adapter, text oracle, or existing Automation permission")
            }
            control = selected
            route = adapter
        } else {
            guard let selected = resolve(selector, in: window, nodes: nodes,
                                         hitAncestors: request.operation == .click || contextMenu,
                                         allowBoundsFallback: !contextMenu,
                                         supports: { action(request, for: $0) != nil }),
                  let resolved = action(request, for: selected) else {
                if contextMenu {
                    return refuseState([.pointer, .buttons, .keyWindow, .tracking], "no scoped AXShowMenu or verified pointer receiver")
                }
                return refuse("missing capability or ambiguous element")
            }
            control = selected
            route = resolved
        }
    }
    let verifier: (() -> Bool)?
    var textPrecondition: (() -> Bool)?
    if [.replaceSelectedText, .replaceRangeWithText, .editText].contains(request.operation) {
        guard let text = request.text, let selection = request.selection,
              let initial = read(control, "AXValue") as? String,
              let range = textRange(selection, in: initial) else { return refuse("invalid text range") }
        let requiresSelection = request.operation != .replaceRangeWithText
        guard !requiresSelection || selectionValue(control) == selection else {
            return refuse("current selection does not match requested text range")
        }
        textPrecondition = {
            (read(control, "AXValue") as? String) == initial &&
                (!requiresSelection || selectionValue(control) == selection)
        }
        let expected = initial.replacingCharacters(in: range, with: text)
        verifier = { (read(control, "AXValue") as? String) == expected }
    } else if request.operation == .retargetInactive {
        verifier = {
            inactiveApp(request.target.pid) && read(app, "AXMainWindow").map { CFEqual($0, window) } == true
                && read(app, "AXFocusedWindow").map { CFEqual($0, window) } == true
        }
    } else if request.operation == .replaceDocumentText {
        guard let initial = request.expectedText, let replacement = request.text,
              textValue(control) == initial else { return refuse("document AX text does not match expectedText") }
        textPrecondition = { textValue(control) == initial }
        verifier = { textValue(control) == replacement }
    } else if let rename {
        textPrecondition = rename.before
        verifier = rename.after
    } else if let semantic {
        verifier = semantic.verify
    } else if request.operation == .newWindow {
        let before = windowIDs(request.target.pid)
        verifier = { !windowIDs(request.target.pid).subtracting(before).isEmpty }
    } else if let expect = request.expect {
        guard let node = resolve(expect.element, in: window, nodes: nodes, supports: { textValue($0) != nil }) else {
            return refuse("missing or ambiguous expected-state probe")
        }
        verifier = { textValue(node) == expect.value }
    } else if contextMenu, request.menuItem == nil {
        verifier = { elementAttribute(control, "AXShownMenuUIElement").map { role($0) == "AXMenu" } == true }
    } else if request.operation == .replaceText, let text = request.text {
        verifier = { (read(control, "AXValue") as? String) == text }
    } else if request.operation == .selectText, let selection = request.selection {
        verifier = { selectionValue(control) == selection }
    } else {
        verifier = nil
    }
    if verifier?() == true { return Result(outcome: .alreadySatisfied, reason: "effect was true before dispatch") }
    guard let focus = Focus.capture(), focus.window != nil,
          focus.pid != request.target.pid || !CFEqual(focus.window, window) else {
        return refuse("human focus unavailable or owns target window")
    }
    let watch = FocusWatch(pid: focus.pid)
    let cursor = CGEvent(source: nil)?.location
    guard let current = uniqueWindow(request.target, in: app), CFEqual(current, window),
          focus.matches(Focus.capture()) else { return refuse("target identity or human focus changed in preflight") }
    switch claim(id, in: journal) {
    case .duplicate: return Result(outcome: .duplicate, reason: "request already claimed; reconcile by observing")
    case .failed: return refuse("journal unavailable; not dispatched")
    case .accepted: break
    }
    guard focus.matches(Focus.capture()) else { return refuse("human focus changed before dispatch; id consumed") }
    guard textPrecondition?() != false else { return refuse("text or selection changed before dispatch; id consumed") }
    if let menuPredicate {
        guard inactiveApp(request.target.pid), let bar = elementAttribute(app, "AXMenuBar"),
              let item = menuCommand(bar, matching: menuPredicate), CFEqual(item, control) else {
            return refuse("application menu command or inactivity changed before dispatch; id consumed")
        }
    }
    if contextMenu, !inactiveApp(request.target.pid) {
        return refuse("context menu experiment requires an inactive target; id consumed")
    }
    if request.operation == .retargetInactive, !inactiveApp(request.target.pid) {
        return refuse("target became active before dispatch; id consumed")
    }
    let status = route.send(to: control)
    var routeName = route.name
    var detail: String?
    var focusChanged = false
    var cursorChanged = false
    var observed = false
    var targetActivated = false
    func observe(verifyEffect: Bool = true) {
        let deadline = ProcessInfo.processInfo.systemUptime + 0.35
        repeat {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.015))
            if !focus.matches(Focus.capture()) { focusChanged = true }
            if CGEvent(source: nil)?.location != cursor { cursorChanged = true }
            if verifyEffect, verifier?() == true { observed = true }
            if initiallyInactive, !inactiveApp(request.target.pid) { targetActivated = true }
        } while ProcessInfo.processInfo.systemUptime < deadline
    }
    observe(verifyEffect: !contextMenu || request.menuItem == nil)
    if contextMenu, let title = request.menuItem {
        if !focusChanged && !watch.changed && !cursorChanged && !targetActivated,
           status == 0, let menu = elementAttribute(control, "AXShownMenuUIElement"), role(menu) == "AXMenu",
           let item = menuCommand(menu, matching: { read($0, "AXTitle") as? String == title }),
           focus.matches(Focus.capture()), !watch.changed, (!initiallyInactive || inactiveApp(request.target.pid)) {
            routeName += "+AXPress"
            let press = Action.perform("AXPress").send(to: item)
            detail = "menu item AXPress status \(press)"
            observe()
        } else {
            detail = "context item not sent: no anchored shown menu or continuity gate failed"
        }
    }
    let outcome: Outcome = (focusChanged || watch.changed || cursorChanged || targetActivated) ? .interference : observed ? .observed : .unknown
    return Result(outcome: outcome, reason: targetActivated ? "target became active during dispatch" : detail,
                  route: routeName, status: status,
                  frontPID: focus.pid, focusChanged: focusChanged, focusNotification: watch.changed,
                  cursorChanged: cursorChanged, targetActivated: initiallyInactive ? targetActivated : nil,
                  effectObserved: verifier == nil ? nil : observed)
}

#if !COORDINATE_RELAY
@main
struct CLI {
    static func main() throws {
        #if ROUTING_PROBE
        try routingProbe()
        return
        #else
        if CommandLine.arguments.dropFirst().elementsEqual(["--windows"]) {
            let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]] ?? []
            let windows = rows.filter { ($0[kCGWindowLayer as String] as? Int) == 0 }
            let data = try JSONSerialization.data(withJSONObject: windows, options: [.sortedKeys])
            print(String(decoding: data, as: UTF8.self))
            return
        }
        guard CommandLine.arguments.count == 2 else {
            FileHandle.standardError.write(Data("usage: control JOURNAL_DIR < request.json\n".utf8))
            exit(64)
        }
        let journal = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        while let line = readLine() {
            do {
                let result = run(try decoder.decode(Request.self, from: Data(line.utf8)), journal: journal)
                print(String(decoding: try encoder.encode(result), as: UTF8.self))
            } catch {
                print("{\"outcome\":\"refused\",\"reason\":\"invalid request JSON\"}")
            }
            fflush(stdout)
        }
        #endif
    }
}
#endif

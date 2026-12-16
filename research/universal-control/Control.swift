import AppKit
import ApplicationServices
import Darwin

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
    case increment, decrement, scrollToVisible
}

struct Request: Codable {
    let target: Target
    let operation: Operation
    var id: UUID? = nil
    var element: Selector? = nil
    var text: String? = nil
    var selection: Selection? = nil
    var expect: Expectation? = nil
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
    var effectObserved: Bool? = nil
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

func resolve(_ selector: Selector, in window: AXUIElement, nodes: [AXUIElement],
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
        var element: AXUIElement?
        if AXUIElementCopyElementAtPosition(window, Float(point.x), Float(point.y), &element) == .success,
           let element, nodes.contains(element), position(element)?.contains(point) == true, matches(element) {
            return element
        }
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

    var name: String {
        switch self {
        case let .perform(name), let .set(name, _), let .parameterized(name, _): name
        }
    }

    func send(to element: AXUIElement) -> AXError {
        switch self {
        case let .perform(name): AXUIElementPerformAction(element, name as CFString)
        case let .set(name, value): AXUIElementSetAttributeValue(element, name as CFString, value)
        case let .parameterized(name, value): sendParameterized(name, value, to: element)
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
    case .inspect: return nil
    case .click:
        guard ["AXButton", "AXCheckBox", "AXRadioButton", "AXSwitch"].contains(role(element)) else { return nil }
        name = "AXPress"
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
    case .replaceSelectedText:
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
    private var observer: AXObserver?

    init(pid: pid_t) {
        let app = AXUIElementCreateApplication(pid)
        let status = AXObserverCreate(pid, { _, _, _, context in
            guard let context else { return }
            Unmanaged<FocusWatch>.fromOpaque(context).takeUnretainedValue().changed = true
        }, &observer)
        guard status == .success, let observer else { return }
        for notification in ["AXFocusedWindowChanged", "AXFocusedUIElementChanged"] {
            AXObserverAddNotification(observer, app, notification as CFString,
                                      Unmanaged.passUnretained(self).toOpaque())
        }
        CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .defaultMode)
    }

    deinit {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
    }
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
    guard let id = request.id, let selector = request.element else { return refuse("mutation requires id and selector") }
    guard let control = resolve(selector, in: window, nodes: nodes, supports: { action(request, for: $0) != nil }),
          let route = action(request, for: control) else { return refuse("missing capability or ambiguous element") }
    let verifier: (() -> Bool)?
    var textPrecondition: (() -> Bool)?
    if request.operation == .replaceSelectedText || request.operation == .replaceRangeWithText {
        guard let text = request.text, let selection = request.selection,
              let initial = read(control, "AXValue") as? String,
              let range = textRange(selection, in: initial) else { return refuse("invalid text range") }
        let requiresSelection = request.operation == .replaceSelectedText
        guard !requiresSelection || selectionValue(control) == selection else {
            return refuse("current selection does not match requested text range")
        }
        textPrecondition = {
            (read(control, "AXValue") as? String) == initial &&
                (!requiresSelection || selectionValue(control) == selection)
        }
        let expected = initial.replacingCharacters(in: range, with: text)
        verifier = { (read(control, "AXValue") as? String) == expected }
    } else if let expect = request.expect {
        guard let node = resolve(expect.element, in: window, nodes: nodes, supports: { textValue($0) != nil }) else {
            return refuse("missing or ambiguous expected-state probe")
        }
        verifier = { textValue(node) == expect.value }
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
    let status = route.send(to: control)
    var focusChanged = false
    var cursorChanged = false
    var observed = false
    let deadline = ProcessInfo.processInfo.systemUptime + 0.35
    repeat {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.015))
        if !focus.matches(Focus.capture()) { focusChanged = true }
        if CGEvent(source: nil)?.location != cursor { cursorChanged = true }
        if verifier?() == true { observed = true }
    } while ProcessInfo.processInfo.systemUptime < deadline
    let outcome: Outcome = (focusChanged || watch.changed || cursorChanged) ? .interference : observed ? .observed : .unknown
    return Result(outcome: outcome, route: route.name, status: status.rawValue,
                  frontPID: focus.pid, focusChanged: focusChanged, focusNotification: watch.changed,
                  cursorChanged: cursorChanged, effectObserved: verifier == nil ? nil : observed)
}

@main
struct CLI {
    static func main() throws {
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
    }
}

import AppKit
import ApplicationServices
import Foundation

func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success ? value : nil
}

func string(_ element: AXUIElement, _ key: String) -> String {
    attribute(element, key) as? String ?? ""
}

func ownedElement(_ root: AXUIElement, _ key: String, _ owner: pid_t) -> AXUIElement? {
    guard let raw = attribute(root, key), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
    let element = raw as! AXUIElement
    var pid: pid_t = 0
    return AXUIElementGetPid(element, &pid) == .success && pid == owner ? element : nil
}

func descendants(_ node: AXUIElement, _ depth: Int) -> [AXUIElement] {
    if depth == 0 { return [] }
    let children = attribute(node, kAXChildrenAttribute) as? [AXUIElement] ?? []
    return children + children.flatMap { descendants($0, depth - 1) }
}

func action(_ node: AXUIElement, _ name: String) -> AXError {
    let status = AXUIElementPerformAction(node, name as CFString)
    print("\(name)=\(status.rawValue)")
    return status
}

func actions(_ node: AXUIElement) -> [String] {
    var names: CFArray?
    AXUIElementCopyActionNames(node, &names)
    return names as? [String] ?? []
}

let args = CommandLine.arguments
let pointPress = args.count == 6 && args[2] == "fixture-point"
let fixtureSubmit = args.count == 4 && args[2] == "fixture-submit"
guard ((3...4).contains(args.count) || pointPress), let pid = Int32(args[1]), AXIsProcessTrusted() else { exit(2) }
let relay = args[2].hasPrefix("relay-")
let app = AXUIElementCreateApplication(pid)
AXUIElementSetMessagingTimeout(app, relay ? 0.75 : 0.25)
let windows = attribute(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
if args.count == 3 && args[2] == "relay-windows" {
    guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow") else { exit(27) }
    let getID = unsafeBitCast(symbol, to: (@convention(c) (AXUIElement, UnsafeMutablePointer<UInt32>) -> Int32).self)
    let matches = windows.compactMap { window -> [String: Any]? in
        let title = string(window, kAXTitleAttribute)
        guard ["Parachute Takeover ", "Parachute IME ", "Parachute Relay "].contains(where: { title.hasPrefix($0) }) else { return nil }
        var id: UInt32 = 0
        return getID(window, &id) == 0 ? ["title": title, "wid": id] : nil
    }
    let focus = ownedElement(app, kAXFocusedWindowAttribute, pid)
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
    let report: [String: Any] = ["windows": matches, "focus": focus.map { string($0, kAXTitleAttribute) } ?? "", "front": front]
    print(String(decoding: try JSONSerialization.data(withJSONObject: report), as: UTF8.self))
    exit(0)
}
if ["fixture", "fixture-scroll"].contains(args[2]), args.count == 4, let wid = UInt32(args[3]),
   let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow") {
    let getID = unsafeBitCast(symbol, to: (@convention(c) (AXUIElement, UnsafeMutablePointer<UInt32>) -> Int32).self)
    let label = args[2] == "fixture-scroll" ? "Fixture scroll destination" : "Fixture increment"
    guard let window = windows.first(where: {
        var candidate: UInt32 = 0
        return getID($0, &candidate) == 0 && candidate == wid
    }), let button = descendants(window, 14).first(where: { node in
        string(node, kAXRoleAttribute) == kAXButtonRole &&
        [kAXTitleAttribute, kAXDescriptionAttribute, "AXHelp"].contains { key in string(node, key) == label }
    }) else { print("Fixture button not exposed"); exit(11) }
    exit(action(button, args[2] == "fixture-scroll" ? "AXScrollToVisible" : kAXPressAction) == .success ? 0 : 12)
}
let matchingWindow: AXUIElement?
if (args.count == 4 || pointPress), let wid = UInt32(args[3]),
   let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow") {
    let getID = unsafeBitCast(symbol, to: (@convention(c) (AXUIElement, UnsafeMutablePointer<UInt32>) -> Int32).self)
    matchingWindow = windows.first { candidate in
        var identifier: UInt32 = 0
        return getID(candidate, &identifier) == 0 && identifier == wid
    }
} else {
    if pointPress || fixtureSubmit || relay { exit(25) }
    matchingWindow = windows.first { string($0, kAXTitleAttribute).hasPrefix("Parachute Takeover B") }
}
guard let window = matchingWindow else { exit(3) }
if args.count == 4 && relay {
    let rawTitle = string(window, kAXTitleAttribute)
    let title = ["Parachute Relay A.txt", "Parachute Relay B.txt"].contains(rawTitle) ? String(rawTitle.dropLast(4)) : rawTitle
    let human = ["Parachute IME A", "Parachute Takeover A", "Parachute Relay A"].contains(title)
    let native = title == "Parachute Relay A" || title == "Parachute Relay B"
    let fixture = title == "Parachute IME A" || title == "Parachute IME B"
    guard human || ["Parachute IME B", "Parachute Relay B", "Parachute Takeover B"].contains(title) else { exit(27) }
    let nodes = descendants(window, 14)
    func labeled(_ node: AXUIElement, _ label: String) -> Bool {
        [kAXTitleAttribute, kAXDescriptionAttribute, "AXHelp"].contains { string(node, $0) == label }
    }
    func part(_ node: AXUIElement?, _ key: String, _ type: AXValueType) -> [CGFloat]? {
        guard let node, let value = attribute(node, key), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        let axValue = value as! AXValue
        if type == .cgPoint {
            var point = CGPoint.zero
            return AXValueGetValue(axValue, type, &point) ? [point.x, point.y] : nil
        }
        var size = CGSize.zero
        return AXValueGetValue(axValue, type, &size) ? [size.width, size.height] : nil
    }
    func geometry(_ node: AXUIElement?) -> [CGFloat] {
        guard let p = part(node, kAXPositionAttribute, .cgPoint),
              let s = part(node, kAXSizeAttribute, .cgSize) else { return [] }
        return p + s
    }
    let editor = nodes.first {
        let role = string($0, kAXRoleAttribute)
        if native { return role == kAXTextAreaRole }
        return role == kAXTextFieldRole && (fixture
            ? string($0, kAXIdentifierAttribute) == "parachute-relay-editor" || labeled($0, "Fixture edit")
            : labeled($0, human ? "Human draft" : "Fixture text"))
    }
    let button = native ? ownedElement(window, kAXCloseButtonAttribute, pid) : nodes.first {
        string($0, kAXRoleAttribute) == kAXButtonRole && labeled($0, fixture ? "Fixture action" : "Fixture increment")
    }
    switch args[2] {
    case "relay-state":
        let active = ownedElement(app, kAXFocusedUIElementAttribute, pid)
        let value = editor.map { string($0, kAXValueAttribute) }
        var range = CFRange(location: 0, length: 0)
        var marked = false
        if let editor, let raw = attribute(editor, "AXMarkedRange"), CFGetTypeID(raw) == AXValueGetTypeID() {
            marked = AXValueGetValue(raw as! AXValue, .cfRange, &range) && range.length > 0
        }
        let bar = nodes.first { string($0, kAXRoleAttribute) == kAXScrollBarRole &&
            string($0, kAXOrientationAttribute) == kAXVerticalOrientationValue }
        let data: [String: Any] = ["editor": geometry(editor), "button": geometry(button),
            "scrollArea": geometry(nodes.first { string($0, kAXRoleAttribute) == kAXScrollAreaRole }),
            "editorValue": value.map { ["", "k", "ka", "か", "にほんご比較"].contains($0) ? $0 : "<other>" } ?? "<missing>",
            "recipient": active.map { string($0, kAXRoleAttribute) } ?? "",
            "editorFocused": editor.map { node in active.map { CFEqual(node, $0) } ?? false } ?? false,
            "marked": marked, "scroll": bar.flatMap { attribute($0, kAXValueAttribute) as? NSNumber } ?? -1]
        print(String(decoding: try JSONSerialization.data(withJSONObject: data, options: [.sortedKeys]), as: UTF8.self))
    case "relay-press":
        guard !human, let button, geometry(button).count == 4 else { exit(28) }
        let rect = geometry(button)
        var hit: AXUIElement?
        let status = AXUIElementCopyElementAtPosition(app, Float(rect[0] + rect[2]/2), Float(rect[1] + rect[3]/2), &hit)
        guard status == .success, let hit, CFEqual(hit, button) else {
            print("hit=\(status.rawValue) validated=false")
            exit(25)
        }
        exit(action(hit, kAXPressAction) == .success ? 0 : 26)
    case "relay-value", "relay-clear", "relay-reset":
        let clear = args[2] == "relay-clear"
        guard clear == human, let editor else { exit(28) }
        let value = args[2] == "relay-value" ? "にほんご比較" : ""
        let status = AXUIElementSetAttributeValue(editor, kAXValueAttribute as CFString, value as CFString)
        let exact = string(editor, kAXValueAttribute) == value
        print("status=\(status.rawValue) exact=\(exact)")
        exit(status == .success && exact ? 0 : 24)
    default: exit(2)
    }
    exit(0)
}
if pointPress {
    guard let x = Float(args[4]), let y = Float(args[5]), x.isFinite, y.isFinite,
          string(window, kAXTitleAttribute).hasPrefix("Parachute Takeover B") else { exit(25) }
    var hit: AXUIElement?
    let status = AXUIElementCopyElementAtPosition(app, x, y, &hit)
    guard status == .success, let hit,
          string(hit, kAXRoleAttribute) == kAXButtonRole,
          string(hit, kAXTitleAttribute) == "Fixture increment",
          descendants(window, 14).contains(where: { CFEqual($0, hit) }) else {
        print("hit=\(status.rawValue) validated=false")
        exit(25)
    }
    exit(action(hit, kAXPressAction) == .success ? 0 : 26)
}
if fixtureSubmit {
    guard string(window, kAXTitleAttribute).hasPrefix("Parachute Takeover B") else { exit(25) }
    let buttons = descendants(window, 14).filter {
        string($0, kAXRoleAttribute) == kAXButtonRole && string($0, kAXTitleAttribute) == "Fixture submit"
    }
    guard buttons.count == 1 else { exit(25) }
    exit(action(buttons[0], kAXPressAction) == .success ? 0 : 26)
}
if ["fixture-selected-text", "fixture-value"].contains(args[2]) {
    guard string(window, kAXTitleAttribute).hasPrefix("Parachute Takeover B"),
          let field = descendants(window, 14).first(where: { node in
        string(node, kAXRoleAttribute) == kAXTextFieldRole &&
            [kAXTitleAttribute, kAXDescriptionAttribute].contains { key in string(node, key) == "Fixture text" }
    }) else { exit(23) }
    let key = args[2] == "fixture-selected-text" ? kAXSelectedTextAttribute : kAXValueAttribute
    let expected = "にほんご比較"
    let result = AXUIElementSetAttributeValue(field, key as CFString, expected as CFString)
    print("status=\(result.rawValue) exact=\(string(field, kAXValueAttribute) == expected)")
    exit(result == .success ? 0 : 24)
}
if args[2] == "minimize" {
    let status = AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
    Thread.sleep(forTimeInterval: 0.45)
    let minimized = attribute(window, kAXMinimizedAttribute) as? Bool
    print("AXMinimized=\(String(describing: minimized)); status=\(status.rawValue)")
    exit(status == .success && minimized == true ? 0 : 20)
}
if args[2] == "window-focus" {
    let local = ownedElement(window, kAXFocusedUIElementAttribute, pid)
    let global = ownedElement(app, kAXFocusedUIElementAttribute, pid)
    let focused = descendants(window, 14).first { (attribute($0, kAXFocusedAttribute) as? Bool) == true }
    func describe(_ node: AXUIElement?) -> String {
        guard let node else { return "none" }
        return [kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute].map { string(node, $0) }.joined(separator: "|")
    }
    let globalInWindow = global.map { element in descendants(window, 14).contains { CFEqual($0, element) } } ?? false
    print("window=\(describe(local)) descendant=\(describe(focused)) app=\(describe(global)) appInWindow=\(globalInWindow)")
    exit(0)
}
let nodes = descendants(window, 14)
if args[2].hasPrefix("omnibox:") || args[2].hasPrefix("suggestion:") {
    let url = String(args[2].split(separator: ":", maxSplits: 1)[1])
    guard let address = nodes.first(where: { node in
        string(node, kAXRoleAttribute) == kAXTextFieldRole &&
        [kAXTitleAttribute, kAXDescriptionAttribute].contains {
            string(node, $0) == "Address and search bar"
        }
    }) else { print("Address field not available"); exit(5) }
    let status = AXUIElementSetAttributeValue(address, kAXValueAttribute as CFString, url as CFString)
    print("AXValue=\(status.rawValue); readback=\(string(address, kAXValueAttribute)); actions=\(actions(address))")
    guard status == .success else { exit(6) }
    if args[2].hasPrefix("suggestion:") {
        Thread.sleep(forTimeInterval: 0.45)
        let candidates = descendants(window, 14).filter { node in
            !CFEqual(node, address) &&
            [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute].contains { key in
                string(node, key).contains(url) || string(node, key).contains(String(url.dropFirst(7)))
            }
        }
        print("Candidate roles/actions: \(candidates.map { "\(string($0, kAXRoleAttribute)): \(actions($0))" })")
        let rows = candidates.filter { actions($0).contains(kAXPressAction) }
        guard rows.count == 1, let row = rows.first else {
            print("Matching AXPress suggestions: \(rows.count)")
            exit(21)
        }
        exit(action(row, kAXPressAction) == .success ? 0 : 22)
    }
    exit(action(address, "AXConfirm") == .success ? 0 : 7)
}
let label = args[2].hasPrefix("press:") ? String(args[2].dropFirst(6))
    : args[2] == "same-tab" ? "Fixture same tab" : "Fixture new tab"
if args[2] == "tab-press" || args[2] == "tab-state" {
    let tabs = nodes.filter { string($0, kAXRoleAttribute) == "AXRadioButton" && actions($0).contains("AXPress") }
    let matches = tabs.filter { node in
        [kAXTitleAttribute, kAXDescriptionAttribute, "AXHelp"].contains {
            string(node, $0).contains("Parachute Takeover C")
        }
    }
    guard matches.count == 1, let tab = matches.first else { print("Fixture tab not exposed"); exit(13) }
    let selected = (attribute(tab, kAXValueAttribute) as? NSNumber)?.intValue
    print("fixtureTabSelected=\(selected.map(String.init) ?? "unknown")")
    if args[2] == "tab-state" { exit(selected == 0 ? 0 : 14) }
    guard selected == 0 else { exit(14) }
    exit(action(tab, kAXPressAction) == .success ? 0 : 15)
}
guard let link = nodes.first(where: { node in
    string(node, kAXRoleAttribute) == "AXLink" && [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, "AXHelp"].contains {
        string(node, $0) == label
    }
}) else { print("Fixture link not found"); exit(4) }
if args[2].hasPrefix("press:") {
    exit(action(link, kAXPressAction) == .success ? 0 : 12)
}

if args[2] == "link-url" {
    let value = attribute(link, "AXURL")
    if let url = value as? URL { print(url.absoluteString) }
    else if let url = value as? String { print(url) }
    else { exit(19) }
    exit(0)
}
if args[2] == "link-open" {
    print("AXURL=\(String(describing: attribute(link, "AXURL"))); actions=\(actions(link))")
    guard actions(link).contains("AXOpen") else { exit(16) }
    exit(action(link, "AXOpen") == .success ? 0 : 17)
}
if args[2] == "same-tab" {
    print("AXURL=\(String(describing: attribute(link, "AXURL"))); actions=\(actions(link))")
    exit(action(link, kAXPressAction) == .success ? 0 : 18)
}
if args[2] == "address" {
    let url = (attribute(link, "AXURL") as? URL) ?? URL(string: string(link, "AXURL"))
    guard let url, url.host == "127.0.0.1", url.path == "/trial",
          let address = nodes.first(where: {
        string($0, kAXRoleAttribute) == kAXTextFieldRole &&
            (string($0, kAXTitleAttribute) == "Address and search bar" ||
             string($0, kAXDescriptionAttribute) == "Address and search bar")
    }) else { print("Link URL or address field not available"); exit(5) }
    let status = AXUIElementSetAttributeValue(address, kAXValueAttribute as CFString, url.absoluteString as CFString)
    print("AXValue=\(status.rawValue)")
    guard status == .success else { exit(6) }
    exit(action(address, "AXConfirm") == .success ? 0 : 7)
}

guard args[2] == "menu", action(link, "AXShowMenu") == .success else { exit(8) }
let system = AXUIElementCreateSystemWide()
for _ in 0..<5 {
    let windowRoots = attribute(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
    let alternateRoots = [ownedElement(system, kAXFocusedUIElementAttribute, pid),
                          ownedElement(app, kAXFocusedUIElementAttribute, pid),
                          ownedElement(app, kAXFocusedWindowAttribute, pid),
                          ownedElement(link, "AXShownMenu", pid),
                          ownedElement(app, "AXShownMenu", pid)].compactMap { $0 }
    let roots = [link, app] + windowRoots + alternateRoots
    let menu = roots.flatMap { root in [root] + descendants(root, 10) }
    let menuItems = Set(menu.filter { string($0, kAXRoleAttribute) == kAXMenuItemRole }
        .map { string($0, kAXTitleAttribute) }.filter { !$0.isEmpty })
    let serverWindows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
    let layers = serverWindows.filter { $0[kCGWindowOwnerPID as String] as? Int32 == pid }
        .compactMap { $0[kCGWindowLayer as String] as? Int }
    print("appAXWindows=\(windowRoots.map { string($0, kAXRoleAttribute) }); serverLayers=\(layers)")
    print("contextCandidates=\(menuItems.filter { $0.contains("Link") || $0.contains("New Tab") }.sorted())")
    if let item = menu.first(where: {
        string($0, kAXRoleAttribute) == kAXMenuItemRole && string($0, kAXTitleAttribute) == "Open Link in New Tab"
    }) {
        exit(action(item, kAXPressAction) == .success ? 0 : 9)
    }
    usleep(100_000)
}
_ = action(link, "AXCancel")
print("Open Link in New Tab not exposed")
exit(10)

import AppKit
import ApplicationServices

private func children(_ element: AXUIElement) -> [AXUIElement] {
    read(element, "AXChildren") as? [AXUIElement] ?? []
}

private func title(_ element: AXUIElement) -> String {
    read(element, "AXTitle") as? String ?? ""
}

private func describe(_ element: AXUIElement) -> [String: Any] {
    ["role": role(element), "names": names(element), "actions": actions(element),
     "title": title(element), "value": textValue(element) ?? "",
     "valueWritable": writable(element, "AXValue"),
     "childrenWritable": writable(element, "AXSelectedChildren"),
     "options": children(element).map(title)]
}

@MainActor
func routingProbe() throws {
    let args = Array(CommandLine.arguments.dropFirst())
    guard args.count >= 2, AXIsProcessTrusted(), let pid = pid_t(args[1]),
          let app = NSRunningApplication(processIdentifier: pid) else { exit(64) }
    let element = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(element, 0.4)
    var result: [String: Any] = [:]
    switch args[0] {
    case "services":
        guard let bar = elementAttribute(element, "AXMenuBar") else { exit(65) }
        let root = children(bar).first { role($0) == "AXMenuBarItem" && title($0) == app.localizedName }
        let service = root.flatMap { descendants($0)?.first { title($0) == "Services" } }
        result["root"] = root.map(title)
        result["service"] = service.map(describe)
        result["items"] = service.flatMap(descendants)?.filter { role($0) == "AXMenuItem" }.map(describe) ?? []
    case "dock":
        guard args.count == 4, app.bundleIdentifier == "com.apple.dock" else { exit(65) }
        let items = descendants(element)?.filter { role($0) == "AXDockItem" && title($0) == args[2] } ?? []
        guard items.count == 1, let item = items.first, actions(item).contains("AXShowMenu") else {
            result["matches"] = items.count
            break
        }
        result["show"] = AXUIElementPerformAction(item, "AXShowMenu" as CFString).rawValue
        defer {
            if let menu = children(item).first(where: { role($0) == "AXMenu" }) {
                AXUIElementPerformAction(menu, "AXCancel" as CFString)
            }
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.5
        var menu: AXUIElement?
        while menu == nil, ProcessInfo.processInfo.systemUptime < deadline {
            menu = children(item).first { role($0) == "AXMenu" }
            if menu == nil { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02)) }
        }
        let menuItems = menu.map(children) ?? []
        result["itemCount"] = menuItems.count
        result["commandMatches"] = menuItems.filter { title($0) == args[3] }.count
        let matches = menuItems.filter {
            title($0) == args[3] && role($0) == "AXMenuItem" &&
                actions($0).contains("AXPress") && read($0, "AXEnabled") as? Bool == true
        }
        if !args[3].isEmpty, matches.count == 1, let command = matches.first {
            result["press"] = AXUIElementPerformAction(command, "AXPress" as CFString).rawValue
        } else if args[3].isEmpty, menu != nil {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.44))
        }
    case "popup":
        guard args.count >= 4, let wid = CGWindowID(args[2]), !app.isActive || args[3] == "inspect",
              let window = uniqueWindow(Target(pid: pid, windowID: wid), in: element),
              let nodes = descendants(window) else { exit(65) }
        let controls = nodes.filter { ["AXPopUpButton", "AXComboBox", "AXMenuButton"].contains(role($0)) }
        result["controls"] = controls.map(describe)
    case "menus":
        let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]] ?? []
        result["ids"] = rows.compactMap { row -> CGWindowID? in
            guard row[kCGWindowOwnerPID as String] as? pid_t == pid,
                  let layer = row[kCGWindowLayer as String] as? Int,
                  [CGWindowLevelForKey(.popUpMenuWindow), CGWindowLevelForKey(.tornOffMenuWindow)].contains(CGWindowLevel(layer))
            else { return nil }
            return row[kCGWindowNumber as String] as? CGWindowID
        }
    case "select":
        guard args.count == 6, let wid = CGWindowID(args[2]), !app.isActive,
              let window = uniqueWindow(Target(pid: pid, windowID: wid), in: element),
              let nodes = descendants(window) else { exit(65) }
        let controls = nodes.filter { ["AXPopUpButton", "AXComboBox", "AXMenuButton"].contains(role($0)) }
        result["controls"] = controls.map(describe)
        if args.count == 6 {
            let matches = controls.filter { names($0).contains(args[4]) || textValue($0) == args[4] }
            guard matches.count == 1, let control = matches.first else { break }
            let options = descendants(control)?.filter { role($0) == "AXMenuItem" && title($0) == args[5] } ?? []
            var status: AXError?
            let before = textValue(control)
            if args[3] == "value", writable(control, "AXValue") {
                status = AXUIElementSetAttributeValue(control, "AXValue" as CFString, args[5] as CFString)
            } else if args[3] == "selected", writable(control, "AXSelectedChildren"), options.count == 1 {
                status = AXUIElementSetAttributeValue(control, "AXSelectedChildren" as CFString, options as CFArray)
            } else if args[3] == "press", options.count == 1, let option = options.first,
                      actions(option).contains("AXPress"), read(option, "AXEnabled") as? Bool == true {
                status = AXUIElementPerformAction(option, "AXPress" as CFString)
            }
            result["before"] = before
            result["after"] = textValue(control)
            result["status"] = status?.rawValue
            result["optionMatches"] = options.count
        }
    default: exit(64)
    }
    let data = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
    print(String(decoding: data, as: UTF8.self))
}

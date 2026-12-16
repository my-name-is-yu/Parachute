import AppKit

private func record(_ event: String, _ fields: [String: Any] = [:]) {
    var row = fields
    row["event"] = event
    row["time"] = ProcessInfo.processInfo.systemUptime
    if let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) {
        FileHandle.standardOutput.write(data + Data([10]))
    }
}

private func hit(_ app: AXUIElement, at point: CGPoint) -> AXUIElement? {
    var found: AXUIElement?
    guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &found) == .success else { return nil }
    return found
}

private func menuWindows(_ pid: pid_t) -> [CGWindowID: CGRect]? {
    guard let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]] else { return nil }
    return Dictionary(uniqueKeysWithValues: rows.compactMap { row in
        guard row[kCGWindowOwnerPID as String] as? pid_t == pid,
              row[kCGWindowLayer as String] as? Int == Int(CGWindowLevelForKey(.popUpMenuWindow)),
              let id = row[kCGWindowNumber as String] as? CGWindowID,
              let bounds = row[kCGWindowBounds as String] as? NSDictionary,
              let rect = CGRect(dictionaryRepresentation: bounds) else { return nil }
        return (id, rect)
    })
}

@MainActor
func routingProbe() throws {
    let argv = Array(CommandLine.arguments.dropFirst())
    guard argv.count == 6, ["control", "observe", "cancel", "preflight"].contains(argv[0]),
          ["drawn", "safari"].contains(argv[1]), let pid = pid_t(argv[2]),
          let wid = CGWindowID(argv[3]), let human = pid_t(argv[4]),
          let delay = Int(argv[5]), (0...400).contains(delay),
          AXIsProcessTrusted(), CGPreflightPostEventAccess(), pid != human else { exit(65) }
    let target = Target(pid: pid, windowID: wid)
    let safari = argv[1] == "safari"
    func safariRow() -> (String, CGRect)? {
        let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]] ?? []
        let owned = rows.filter { $0[kCGWindowOwnerPID as String] as? pid_t == pid &&
                                  $0[kCGWindowLayer as String] as? Int == 0 }
        guard let row = owned.first(where: { $0[kCGWindowNumber as String] as? CGWindowID == wid }),
              let title = row[kCGWindowName as String] as? String, title.hasPrefix("Universal Semantic "),
              owned.filter({ $0[kCGWindowName as String] as? String == title }).count == 1,
              let raw = row[kCGWindowBounds as String] as? NSDictionary,
              let rect = CGRect(dictionaryRepresentation: raw) else { return nil }
        return (title, rect)
    }
    let safariTarget = safari ? safariRow() : nil
    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == human,
          let baseline = menuWindows(pid), baseline.isEmpty,
          let bounds = safari ? safariTarget?.1 : windowBounds(target) else {
        record("setup-refused", ["front": NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0,
                                 "human": human, "bounds": windowBounds(target) != nil,
                                 "menus": menuWindows(pid)?.count ?? -1])
        exit(65)
    }
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.12)
    let matchingWindows = (read(app, "AXWindows") as? [AXUIElement] ?? []).filter {
        position($0).map { similarBounds($0, bounds) } == true &&
            (!safari || read($0, "AXTitle") as? String == safariTarget?.0)
    }
    let nodes = matchingWindows.count == 1 ? descendants(matchingWindows[0]) ?? [] : []
    let candidates = nodes.filter {
        safari ? role($0) == "AXTextField" && names($0).contains("Editor")
            : names($0).contains("Drawn menu pad")
    }
    guard candidates.count == 1 else {
        record("setup-refused", ["windowMatches": matchingWindows.count, "candidates": candidates.count])
        exit(66)
    }
    let editor = candidates[0]
    let roleAtPoint = safari ? role(editor) : position(editor).flatMap {
        hit(app, at: CGPoint(x: $0.midX, y: $0.midY))
    }.map(role) ?? ""
    let knownRisk = safari || ["AXMenuButton", "AXPopUpButton", "AXMenuItem"].contains(roleAtPoint)
    record("preflight", ["role": roleAtPoint, "knownRisk": knownRisk])

    let blocked = argv[0] == "control" || (argv[0] == "preflight" && knownRisk)
    let start = DispatchTime.now()
    let marker = DispatchGroup()
    func scheduleMarker() {
        marker.enter()
        DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + .milliseconds(delay)) {
            defer { marker.leave() }
            guard let source = CGEventSource(stateID: .hidSystemState) else { return }
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { return }
                event.setIntegerValueField(.eventSourceUserData, value: (0x50415241 << 16) | 1)
                let text: [UInt16] = [97]
                event.keyboardSetUnicodeString(stringLength: text.count, unicodeString: text)
                if down { record("marker-post") }
                event.post(tap: .cghidEventTap)
            }
        }
    }
    let matched = argv[0]
    let monitor = DispatchGroup()
    monitor.enter()
    DispatchQueue.global(qos: .userInteractive).async {
        defer { monitor.leave() }
        var observed: CGWindowID?
        let deadline = start + .milliseconds(500)
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        while DispatchTime.now() < deadline {
            if let windows = menuWindows(pid) {
                if let observed, windows[observed] == nil {
                    record("menu-gone", ["window": observed])
                    return
                }
                if observed == nil, let (id, rect) = windows.first, windows.count == 1 {
                    observed = id
                    record("menu-seen", ["window": id])
                    if matched == "cancel" || matched == "observe" || matched == "preflight" {
                        if matched != "cancel" { Thread.sleep(forTimeInterval: 0.33) }
                        var candidate = hit(app, at: CGPoint(x: rect.midX, y: rect.midY))
                        for _ in 0..<5 {
                            guard let element = candidate else { break }
                            if role(element) == "AXMenu" {
                                record("cancel-call")
                                let status = AXUIElementPerformAction(element, "AXCancel" as CFString)
                                record("cancel-return", ["status": status.rawValue])
                                break
                            }
                            candidate = elementAttribute(element, "AXParent")
                        }
                    }
                }
            }
            Thread.sleep(forTimeInterval: 0.002)
        }
        if let observed { record("menu-unconfirmed", ["window": observed]) }
    }
    if blocked {
        record("refused", ["mode": argv[0]])
        scheduleMarker()
    } else if NSWorkspace.shared.frontmostApplication?.processIdentifier == human,
              safari ? safariRow()?.0 == safariTarget?.0 && safariRow()?.1 == bounds : windowBounds(target) == bounds {
        record("trigger")
        scheduleMarker()
        record("trigger-return", ["status": AXUIElementPerformAction(editor, "AXShowMenu" as CFString).rawValue])
    } else {
        record("refused", ["mode": "identity or foreground changed"])
        scheduleMarker()
    }
    marker.wait()
    monitor.wait()
}

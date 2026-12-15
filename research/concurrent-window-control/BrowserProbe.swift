import AppKit
import ApplicationServices

@main
@MainActor
struct BrowserProbe {
    static func main() {
        guard CommandLine.arguments.count == 2, let pid = Int32(CommandLine.arguments[1]),
              AXIsProcessTrusted() else { exit(2) }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        let expectedPage = "Parachute Browser Fixture B"
        func window() -> AXUIElement? {
            (ax(app, "AXWindows") as? [AXUIElement])?.first(where: {
                (ax($0, "AXTitle") as? String)?.hasPrefix(expectedPage) == true
            })
        }
        let end = Date().addingTimeInterval(5)
        while window() == nil && Date() < end { usleep(100_000) }
        guard let target = window() else { emit("refused", ["reason": "test page not found"]); exit(3) }
        func find(_ root: AXUIElement, _ role: String, _ label: String? = nil, depth: Int = 0) -> AXUIElement? {
            if ax(root, "AXRole") as? String == role, label == nil || ["AXTitle", "AXDescription", "AXValue"]
                .contains(where: { ax(root, $0) as? String == label }) {
                return root
            }
            guard depth < 11 else { return nil }
            for node in ax(root, "AXChildren") as? [AXUIElement] ?? [] {
                if let match = find(node, role, label, depth: depth + 1) { return match }
            }
            return nil
        }
        func snapshot(_ kind: String) {
            emit(kind, [
                "front": front(), "targetPid": pid,
                "toolbar": find(target, "AXToolbar") != nil, "webArea": find(target, "AXWebArea") != nil,
                "webButton": find(target, "AXButton", "Fixture Web Button") != nil,
                "draft": find(target, "AXTextArea", "Fixture Draft") != nil || find(target, "AXTextField", "Fixture Draft") != nil,
            ])
        }
        snapshot("chrome-before")
        let status = AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, NSNumber(value: true))
        emit("chrome-manual-accessibility", ["status": status.rawValue])
        usleep(350_000)
        snapshot("chrome-after")
        guard let button = find(target, "AXButton", "Fixture Web Button") else { exit(4) }
        for expected in [1, 2] {
            let result = AXUIElementPerformAction(button, kAXPressAction as CFString)
            usleep(180_000)
            emit("chrome-press", ["click": expected, "status": result.rawValue, "front": front(),
                                  "clicked": find(target, "AXStaticText", "Fixture clicks: \(expected)") != nil])
        }
        if let field = find(target, "AXTextArea", "Fixture Draft") ?? find(target, "AXTextField", "Fixture Draft") {
            let result = AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, targetText as CFString)
            usleep(150_000)
            emit("chrome-text", ["status": result.rawValue, "front": front(), "matches": ax(field, "AXValue") as? String == targetText])
        }
    }
}

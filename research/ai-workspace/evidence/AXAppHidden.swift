import ApplicationServices
import Foundation

let arguments = CommandLine.arguments
guard arguments.count >= 3, let pid = Int32(arguments[1]), pid > 0 else { exit(2) }
let app = AXUIElementCreateApplication(pid)
AXUIElementSetMessagingTimeout(app, 1)
let attribute = kAXHiddenAttribute as CFString
func readAX(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}
func children(_ element: AXUIElement) -> [AXUIElement] {
    readAX(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
}
let result: AXError?
switch arguments[2] {
case "press":
    guard arguments.count == 4, readAX(app, kAXHiddenAttribute) as? Bool == true,
          let bar = readAX(app, kAXMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID(),
          let file = children(bar as! AXUIElement).first(where: { readAX($0, kAXTitleAttribute) as? String == "File" }),
          let item = children(file).flatMap(children).first(where: {
              readAX($0, kAXTitleAttribute) as? String == arguments[3]
          }) else { exit(4) }
    result = AXUIElementPerformAction(item, kAXPressAction as CFString)
case "hide", "unhide":
    result = AXUIElementSetAttributeValue(app, attribute, arguments[2] == "hide" ? kCFBooleanTrue : kCFBooleanFalse)
case "status":
    result = nil
default:
    exit(2)
}
var value: CFTypeRef?
let read = AXUIElementCopyAttributeValue(app, attribute, &value)
let hidden = value as? Bool
let row: [String: Any] = ["set": result.map { $0.rawValue as Any } ?? NSNull(),
                          "read": read.rawValue, "hidden": hidden.map { $0 as Any } ?? NSNull()]
let json = try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
print(String(decoding: json, as: UTF8.self))
if read != .success || hidden == nil || (result != nil && result != .success) { exit(3) }

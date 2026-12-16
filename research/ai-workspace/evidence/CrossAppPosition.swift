import ApplicationServices
import Foundation

let args = CommandLine.arguments
guard args.count == 5, let pid = Int32(args[1]), let id = UInt32(args[2]),
      let x = Double(args[3]), x.isFinite, let y = Double(args[4]), y.isFinite,
      let sym = dlsym(dlopen(nil, RTLD_LAZY), "_AXUIElementGetWindow") else { exit(2) }
typealias GetID = @convention(c) (AXUIElement, UnsafeMutablePointer<UInt32>) -> Int32
let getID = unsafeBitCast(sym, to: GetID.self)
let app = AXUIElementCreateApplication(pid)
AXUIElementSetMessagingTimeout(app, 0.5)
var raw: CFTypeRef?
guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &raw) == .success,
      let windows = raw as? [AXUIElement], let window = windows.first(where: {
          var number: UInt32 = 0
          return getID($0, &number) == 0 && number == id
      }) else { exit(3) }
var point = CGPoint(x: x, y: y)
guard let value = AXValueCreate(.cgPoint, &point) else { exit(4) }
let result = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
print(result.rawValue)
if result != .success { exit(5) }

import ApplicationServices
import Foundation

private typealias Connection = @convention(c) () -> UInt32
private typealias CopySpaces = @convention(c) (UInt32, Int32, CFArray) -> Unmanaged<CFArray>?

func axFrame(_ window: AXUIElement) -> CGRect? {
    var position: CFTypeRef?, size: CFTypeRef?
    guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &position) == .success,
          AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &size) == .success,
          let position, let size, CFGetTypeID(position) == AXValueGetTypeID(),
          CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
    var point = CGPoint.zero
    var dimensions = CGSize.zero
    guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
          AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { return nil }
    return CGRect(origin: point, size: dimensions)
}

let args = CommandLine.arguments
guard args.count >= 4, let pid = Int32(args[1]), let id = UInt32(args[2]),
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
let result: AXError
if args.count == 4 && args[3] == "raise" {
    result = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
} else if args.count == 10 && args[3] == "restore-position" {
    guard let space = UInt64(args[4]), let display = UInt32(args[5]),
          CGDisplayIsActive(display) != 0, let x = Double(args[6]), let y = Double(args[7]),
          let width = Double(args[8]), let height = Double(args[9]),
          [x, y, width, height].allSatisfy({ $0.isFinite }), width > 0, height > 0,
          let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
          let activeConnection = dlsym(sky, "CGSMainConnectionID"),
          let copySpaces = dlsym(sky, "SLSCopySpacesForWindows") else { exit(2) }
    let connection = unsafeBitCast(activeConnection, to: Connection.self)()
    let spaces = unsafeBitCast(copySpaces, to: CopySpaces.self)
    let ids = [NSNumber(value: id)] as CFArray
    let target = CGRect(x: x, y: y, width: width, height: height)
    func verifiedFrame() -> CGRect? {
        var actualID: UInt32 = 0
        guard getID(window, &actualID) == 0, actualID == id,
              let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]],
              let row = rows.first(where: {
                  $0[kCGWindowNumber as String] as? UInt32 == id &&
                  $0[kCGWindowOwnerPID as String] as? Int32 == pid
              }), let bounds = row[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds), frame == axFrame(window),
              spaces(connection, 0x7, ids)?.takeRetainedValue() as? [UInt64] == [space],
              CGDisplayBounds(display).contains(frame), frame.size == target.size else { return nil }
        return frame
    }
    guard CGDisplayBounds(display).contains(target), let before = verifiedFrame() else { exit(3) }
    if before == target {
        result = .success
    } else {
        var point = target.origin
        guard let value = AXValueCreate(.cgPoint, &point) else { exit(4) }
        result = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
        if result == .success {
            for _ in 0..<20 {
                if verifiedFrame() == target { break }
                Thread.sleep(forTimeInterval: 0.025)
            }
            guard verifiedFrame() == target else { exit(6) }
        }
    }
} else {
    guard args.count == 5, let x = Double(args[3]), x.isFinite,
          let y = Double(args[4]), y.isFinite else { exit(2) }
    var point = CGPoint(x: x, y: y)
    guard let value = AXValueCreate(.cgPoint, &point) else { exit(4) }
    result = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
}
print(result.rawValue)
if result != .success { exit(5) }

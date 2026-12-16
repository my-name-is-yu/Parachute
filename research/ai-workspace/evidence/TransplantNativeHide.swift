import ApplicationServices
import Darwin

private typealias Connection = @convention(c) () -> UInt32
private typealias Alpha = @convention(c) (UInt32, UInt32, Float) -> Int32
private typealias Order = @convention(c) (UInt32, UInt32, Int32, UInt32) -> Int32

let args = CommandLine.arguments
guard args.count == 4, let pid = Int32(args[2]), let wid = UInt32(args[3]),
      let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, wid) as? [[String: Any]],
      let window = windows.first,
      window[kCGWindowOwnerPID as String] as? Int32 == pid,
      window[kCGWindowOwnerName as String] as? String == "Google Chrome",
      window[kCGWindowLayer as String] as? Int == 0,
      window[kCGWindowIsOnscreen as String] as? Bool == true,
      let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
      let connection = dlsym(sky, "CGSMainConnectionID")
else { exit(2) }
private let cid = unsafeBitCast(connection, to: Connection.self)()
let status: Int32
switch args[1] {
case "alpha":
    guard let setter = dlsym(sky, "SLSSetWindowAlpha") else { exit(3) }
    status = unsafeBitCast(setter, to: Alpha.self)(cid, wid, 0)
case "order":
    guard let setter = dlsym(sky, "SLSOrderWindow") else { exit(3) }
    status = unsafeBitCast(setter, to: Order.self)(cid, wid, 0, 0)
default: exit(2)
}
print(status)

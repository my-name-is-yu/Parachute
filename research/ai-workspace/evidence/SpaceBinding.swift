import Foundation
import Darwin

let args = CommandLine.arguments
guard args.count == 4, ["none", "darwin", "distributed"].contains(args[3]) else { exit(2) }
let domain = "com.apple.spaces" as CFString
let key = "app-bindings" as CFString
let bundle = args[1].lowercased()
let space = args[2] == "-" ? nil : args[2]
guard space == nil || UUID(uuidString: args[2]) != nil else { exit(2) }
let began = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
let stored = CFPreferencesCopyAppValue(key, domain)
guard stored == nil || stored is [String: String] else { exit(4) }
var bindings = stored as? [String: String] ?? [:]
bindings[bundle] = space
CFPreferencesSetAppValue(key, bindings.isEmpty ? nil : bindings as CFDictionary, domain)
guard CFPreferencesAppSynchronize(domain) else { exit(3) }
let written = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
let notice = CFNotificationName(rawValue: "com.apple.dock.prefchanged" as CFString)
if args[3] == "darwin" {
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), notice, nil, nil, true)
} else if args[3] == "distributed" {
    CFNotificationCenterPostNotification(CFNotificationCenterGetDistributedCenter(), notice, nil, nil, true)
}
let readback = CFPreferencesCopyAppValue(key, domain) as? [String: String] ?? [:]
guard readback == bindings else { exit(5) }
let data = try JSONSerialization.data(withJSONObject: [
    "began": began, "written": written, "returned": clock_gettime_nsec_np(CLOCK_UPTIME_RAW),
    "bindings": readback, "notice": args[3]
], options: .sortedKeys)
print(String(decoding: data, as: UTF8.self))

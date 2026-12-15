import AppKit
import CoreGraphics

let humanTag: Int64 = 0x50415241
let agentTag: Int64 = 0x50415242
let targetText = (1...50).map(String.init).joined(separator: " ")

func emit(_ kind: String, _ fields: [String: Any] = [:]) {
    var record = fields
    record["kind"] = kind
    record["t"] = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    record["pid"] = getpid()
    guard var data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]) else { return }
    data.append(10)
    FileHandle.standardOutput.write(data)
}

func windows() -> [[String: Any]] {
    CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
}

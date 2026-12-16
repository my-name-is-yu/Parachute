import AppKit
import InputMethodKit

@objc(ParachuteIMKCanaryController)
final class CanaryController: IMKInputController {}

guard let server = IMKServer(name: "ParachuteIMKCanary_Connection",
                             bundleIdentifier: "org.parachute.research.IMKCanary") else { exit(1) }
withExtendedLifetime(server) { RunLoop.current.run() }

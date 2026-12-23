import AppKit
import RavanCore

try? Paths.prepare()
guard let lock = InstanceLock(path: Paths.lock) else { exit(0) }

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.accessory)
application.run()

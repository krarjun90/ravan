import AppKit
import RavanCore

if AgentSession(holdsQuestions: false).isAppRunning() { exit(0) }

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.accessory)
application.run()

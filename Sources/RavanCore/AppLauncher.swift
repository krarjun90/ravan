import Foundation

public enum AppLauncher {
    public static let label = "local.arjun.ravan"

    public static var appPath: String {
        let helper = URL(fileURLWithPath: Bundle.main.executablePath ?? "").resolvingSymlinksInPath()
        let app = helper.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return app.pathExtension == "app" ? app.path : "/Applications/Ravan.app"
    }

    public static func launch() {
        guard ProcessInfo.processInfo.environment["RAVAN_HOME"] == nil else { return }
        if run("/bin/launchctl", ["kickstart", "gui/\(getuid())/\(label)"]).status == 0 { return }
        run("/usr/bin/open", ["-g", appPath])
    }

    @discardableResult
    public static func run(_ tool: String, _ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return (127, "\(error.localizedDescription)") }
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: output, as: UTF8.self))
    }
}

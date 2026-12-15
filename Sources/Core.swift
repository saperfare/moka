import Foundation
import CoreGraphics

// The engine: everything that touches the system. No UI here, so the app, the CLI, the MCP server
// and the Raycast commands all share one implementation.
// Needs /etc/sudoers.d/pmset (NOPASSWD for `pmset -a disablesleep 0|1`).

enum Mode: String, CaseIterable {
    case rest, awake, dark
}

enum Engine {
    /// Read from the app bundle, also when the CLI runs through a symlink.
    static let version: String = {
        let exe = URL(fileURLWithPath: Bundle.main.executablePath ?? CommandLine.arguments[0]).resolvingSymlinksInPath()
        let app = exe.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return Bundle(url: app)?.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    }()

    /// Lid-closed awake mode, read from `pmset -g` (SleepDisabled 1).
    static func readAwake() -> Bool {
        run("/usr/bin/pmset", ["-g"]).out.split(separator: "\n").first { $0.contains("SleepDisabled") }?
            .split(whereSeparator: \.isWhitespace).last == "1"
    }

    static func readLidClosed() -> Bool {
        run("/usr/sbin/ioreg", ["-r", "-k", "AppleClamshellState", "-d", "4"]).out.contains("\"AppleClamshellState\" = Yes")
    }

    /// Returns false when the sudo rule is missing.
    @discardableResult
    static func setAwake(_ on: Bool) -> Bool {
        run("/usr/bin/sudo", ["-n", "/usr/bin/pmset", "-a", "disablesleep", on ? "1" : "0"]).status == 0
    }

    /// Dark is derived from the real brightness, so it follows the brightness keys too.
    static func current() -> Mode {
        guard readAwake() else { return .rest }
        return (Brightness.get() ?? 1) < 0.01 ? .dark : .awake
    }

    static func status() -> String {
        let b = Brightness.get().map { "\(Int(($0 * 100).rounded()))%" } ?? "unknown"
        return "mode: \(current().rawValue), lid: \(readLidClosed() ? "closed" : "open"), brightness: \(b)"
    }

    static func statusJSON() -> String {
        var d: [String: Any] = ["mode": current().rawValue, "lid": readLidClosed() ? "closed" : "open", "app": Remote.appRunning]
        if let b = Brightness.get() { d["brightness"] = Int((b * 100).rounded()) }
        return String(decoding: try! JSONSerialization.data(withJSONObject: d, options: .sortedKeys), as: UTF8.self)
    }

    @discardableResult
    static func run(_ path: String, _ args: [String]) -> (out: String, status: Int32) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        do { try p.run() } catch { return ("", -1) }
        p.waitUntilExit()
        return (String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self), p.terminationStatus)
    }
}

/// Mode changes from outside the app (CLI, MCP, Raycast) go through the menu bar app, which owns the
/// countdown and restores the brightness. The app is launched in the background when needed.
enum Remote {
    static let bundleID = "com.gengiord.moka"  // kept from the first release so settings survive
    private static let channel = Notification.Name("com.gengiord.moka.select")

    /// Called by the app: run the handler for every request.
    static func listen(_ handler: @escaping (Mode) -> Void) {
        DistributedNotificationCenter.default().addObserver(forName: channel, object: nil, queue: .main) { n in
            (n.object as? String).flatMap(Mode.init(rawValue:)).map(handler)
        }
    }

    /// The CLI and the MCP server run the same executable with arguments: only the bare one is the app.
    static var appRunning: Bool {
        Engine.run("/usr/bin/pgrep", ["-f", "mokabar.app/Contents/MacOS/mokabar$"]).status == 0
    }

    /// Ask the app for a mode, then read the real state back. Returns a message and whether it worked.
    static func request(_ m: Mode) -> (String, Bool) {
        if !appRunning {
            Engine.run("/usr/bin/open", ["-g", "-b", bundleID])
            Thread.sleep(forTimeInterval: 2)
        }
        DistributedNotificationCenter.default().postNotificationName(channel, object: m.rawValue, userInfo: nil, deliverImmediately: true)
        for _ in 0..<8 {  // up to 2 s for the app to apply it
            Thread.sleep(forTimeInterval: 0.25)
            let now = Engine.current()
            if m == .dark && now == .awake { return ("awake now, screen goes dark in 5 seconds", true) }
            if now == m { return (Engine.status(), true) }
        }
        return ("mokabar did not switch to \(m.rawValue). Check that the app is installed and the sudo rule is in place. \(Engine.status())", false)
    }
}

// ponytail: private DisplayServices API (no public one for built-in brightness); breaks if Apple removes it
enum Brightness {
    private typealias Get = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (UInt32, Float) -> Int32
    private static let lib = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)

    private static var builtin: CGDirectDisplayID? { Externals.online().first { CGDisplayIsBuiltin($0) != 0 } }

    static func get() -> Float? {
        guard let id = builtin, let f = dlsym(lib, "DisplayServicesGetBrightness") else { return nil }
        var b: Float = 0
        return unsafeBitCast(f, to: Get.self)(id, &b) == 0 ? b : nil
    }

    static func set(_ v: Float) {
        guard let id = builtin, let f = dlsym(lib, "DisplayServicesSetBrightness") else { return }
        _ = unsafeBitCast(f, to: Set.self)(id, v)
    }
}

/// External monitors in dark mode: no brightness API works on all of them, so the picture goes black
/// through the gamma table. The system drops it by itself when the app quits.
// ponytail: gamma black, the monitor backlight stays on; real power off needs DDC (IOAVService), add if it matters
enum Externals {
    private(set) static var black = false

    static func online() -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var n: UInt32 = 0
        CGGetOnlineDisplayList(16, &ids, &n)
        return Array(ids.prefix(Int(n)))
    }

    /// Safe to call again: a monitor plugged in while dark goes black at the next call.
    static func setBlack(_ on: Bool) {
        if on {
            for id in online() where CGDisplayIsBuiltin(id) == 0 {
                CGSetDisplayTransferByFormula(id, 0, 0, 1, 0, 0, 1, 0, 0, 1)  // max 0 on every channel
            }
        } else if black {
            CGDisplayRestoreColorSyncSettings()
        }
        black = on
    }
}

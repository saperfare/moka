import SwiftUI
import ServiceManagement

// Menu bar toggle for lid-closed awake mode (pmset disablesleep).
// Needs /etc/sudoers.d/pmset (NOPASSWD for `pmset -a disablesleep 0|1`).

@main
struct MokaApp: App {
    @StateObject private var state = SleepState()

    var body: some Scene {
        MenuBarExtra {
            Panel(state: state)
        } label: {
            Image(systemName: state.dark ? "moon.fill" : state.awake ? "cup.and.saucer.fill" : "cup.and.saucer")
        }
        .menuBarExtraStyle(.window)
    }
}

final class SleepState: ObservableObject {
    @Published var awake = false
    @Published var dark = false
    @Published var error: String?
    @AppStorage("darkOnLid") var darkOnLid = true
    private var timer: Timer?
    private var lidWasClosed = false

    init() {
        // Launch at login is on by default: register once, then the panel switch decides
        if !UserDefaults.standard.bool(forKey: "loginRegistered"), (try? SMAppService.mainApp.register()) != nil {
            UserDefaults.standard.set(true, forKey: "loginRegistered")
        }
        refresh()
        // ponytail: polling every 3s, catches changes made from the terminal too
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.refresh() }
    }

    func refresh() {
        let out = run("/usr/bin/pmset", ["-g"]).out
        let line = out.split(separator: "\n").first { $0.contains("SleepDisabled") }
        awake = line?.split(whereSeparator: \.isWhitespace).last == "1"

        // Lid closed while awake: brightness to 0 (no display sleep, so no screen lock); restore on open
        let lidClosed = run("/usr/sbin/ioreg", ["-r", "-k", "AppleClamshellState", "-d", "4"]).out
            .contains("\"AppleClamshellState\" = Yes")
        if lidClosed && !lidWasClosed && awake && darkOnLid, let b = Brightness.get(), b > 0 {
            savedBrightness = b
            Brightness.set(0)
        } else if !lidClosed && lidWasClosed, let b = savedBrightness {
            Brightness.set(b)
            savedBrightness = nil
        }
        lidWasClosed = lidClosed

        // Derived from the real brightness: follows `moka dark` from the terminal and the brightness keys
        if !lidClosed { dark = awake && (Brightness.get() ?? 1) < 0.01 }
    }
    private var savedBrightness: Float?
    private var brightnessBeforeDark: Float?

    /// Dark mode: awake plus brightness 0 right now, screen still on.
    func setDark(_ on: Bool) {
        if on {
            if !awake { set(true) }
            guard awake else { return }
            if let b = Brightness.get(), b > 0 { brightnessBeforeDark = b }
            Brightness.set(0)
        } else {
            Brightness.set(brightnessBeforeDark ?? 0.5)
            brightnessBeforeDark = nil
        }
        dark = on
    }

    func set(_ on: Bool) {
        if !on && dark { setDark(false) }
        let r = run("/usr/bin/sudo", ["-n", "/usr/bin/pmset", "-a", "disablesleep", on ? "1" : "0"])
        error = r.status == 0 ? nil : "Regola sudo mancante (/etc/sudoers.d/pmset)"
        refresh()
    }

    private func run(_ path: String, _ args: [String]) -> (out: String, status: Int32) {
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

struct Panel: View {
    @ObservedObject var state: SleepState
    @State private var atLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: state.awake ? "cup.and.saucer.fill" : "cup.and.saucer")
                    .font(.title2)
                    .foregroundStyle(state.awake ? Color.orange : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Schermo chiuso").font(.headline)
                    Text(state.awake ? "Il Mac resta sveglio" : "Il Mac va in stop")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("", isOn: Binding(get: { state.awake }, set: { state.set($0) }))
                    .toggleStyle(.switch).labelsHidden()
            }
            if let e = state.error {
                Text(e).font(.caption).foregroundStyle(.red)
            }
            Toggle("Schermo al buio adesso", isOn: Binding(get: { state.dark }, set: { state.setDark($0) }))
                .toggleStyle(.switch).controlSize(.small)
            Toggle("Luminosità a 0 a coperchio chiuso", isOn: $state.darkOnLid)
                .toggleStyle(.switch).controlSize(.small)
            Divider()
            Toggle("Avvia al login", isOn: $atLogin)
                .toggleStyle(.switch).controlSize(.small)
                .onChange(of: atLogin) { _, on in
                    try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                }
            Button("Esci") { NSApp.terminate(nil) }
                .buttonStyle(.plain).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 260)
    }
}

// ponytail: private DisplayServices API (no public one for built-in brightness); breaks if Apple removes it
enum Brightness {
    private typealias Get = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (UInt32, Float) -> Int32
    private static let lib = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)

    private static var builtin: CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 8)
        var n: UInt32 = 0
        CGGetOnlineDisplayList(8, &ids, &n)
        return ids.prefix(Int(n)).first { CGDisplayIsBuiltin($0) != 0 }
    }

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

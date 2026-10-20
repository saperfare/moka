import SwiftUI
import ServiceManagement

// Menu bar toggle for lid-closed awake mode (pmset disablesleep).
// Needs /etc/sudoers.d/pmset (NOPASSWD for `pmset -a disablesleep 0|1`).

@main
struct CaffeineBarApp: App {
    @StateObject private var state = SleepState()

    var body: some Scene {
        MenuBarExtra {
            Panel(state: state)
        } label: {
            Image(systemName: state.awake ? "cup.and.saucer.fill" : "cup.and.saucer")
        }
        .menuBarExtraStyle(.window)
    }
}

final class SleepState: ObservableObject {
    @Published var awake = false
    @Published var error: String?
    @AppStorage("darkOnLid") var darkOnLid = true
    private var timer: Timer?
    private var lidWasClosed = false

    init() {
        refresh()
        // ponytail: polling every 3s, catches changes made from the terminal too
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.refresh() }
    }

    func refresh() {
        let out = run("/usr/bin/pmset", ["-g"]).out
        let line = out.split(separator: "\n").first { $0.contains("SleepDisabled") }
        awake = line?.split(whereSeparator: \.isWhitespace).last == "1"

        // Lid just closed while awake: turn the display off, the system keeps running
        let lidClosed = run("/usr/sbin/ioreg", ["-r", "-k", "AppleClamshellState", "-d", "4"]).out
            .contains("\"AppleClamshellState\" = Yes")
        if lidClosed && !lidWasClosed && awake && darkOnLid {
            _ = run("/usr/bin/pmset", ["displaysleepnow"])
        }
        lidWasClosed = lidClosed
    }

    func set(_ on: Bool) {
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
            Toggle("Schermo spento a coperchio chiuso", isOn: $state.darkOnLid)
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

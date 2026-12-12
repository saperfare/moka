import SwiftUI
import ServiceManagement

// Menu bar toggle for lid-closed awake mode (pmset disablesleep).
// Needs /etc/sudoers.d/pmset (NOPASSWD for `pmset -a disablesleep 0|1`).

@main
enum Main {
    static func main() {
        let args = CommandLine.arguments
        // Used by build.sh to draw the app icon, and to check the panel without opening it
        if let i = args.firstIndex(of: "--iconset"), i + 1 < args.count { return Render.iconset(args[i + 1]) }
        if let i = args.firstIndex(of: "--preview"), i + 1 < args.count { return Render.previews(args[i + 1]) }
        if args.contains("--mcp") { return MCP.serve() }
        MokaApp.main()
    }
}

struct MokaApp: App {
    @StateObject private var state = SleepState()

    var body: some Scene {
        MenuBarExtra {
            Panel(state: state)
        } label: {
            Image(nsImage: MokaArt.menuIcon(state.mode))
                .accessibilityLabel("Moka, \(state.mode.title)")
        }
        .menuBarExtraStyle(.window)
    }
}

enum Mode: String, CaseIterable {
    case rest, awake, dark

    var title: String {
        switch self {
        case .rest: "Riposo"
        case .awake: "Sveglio"
        case .dark: "Al buio"
        }
    }
    var headline: String {
        switch self {
        case .rest: "Moka spenta"
        case .awake: "Caffè sul fuoco"
        case .dark: "Sveglio al buio"
        }
    }
    var detail: String {
        switch self {
        case .rest: "A schermo chiuso il Mac va in stop"
        case .awake: "Il Mac lavora anche a schermo chiuso"
        case .dark: "Luminosità a zero, il Mac lavora"
        }
    }
    var symbol: String {
        switch self {
        case .rest: "zzz"
        case .awake: "flame.fill"
        case .dark: "moon.fill"
        }
    }
}

final class SleepState: ObservableObject {
    @Published var awake = false
    @Published var dark = false
    @Published var error: String?
    @AppStorage("darkOnLid") var darkOnLid = true
    /// Seconds left before the screen goes dark, nil when no countdown is running
    @Published var countdown: Int?
    private var countdownTimer: Timer?
    private var timer: Timer?
    private var lidWasClosed = false

    var mode: Mode { dark ? .dark : awake ? .awake : .rest }

    func select(_ m: Mode) {
        let wasCounting = countdown != nil
        stopCountdown()
        guard m != mode, !(wasCounting && m == .dark) else { return }  // second click on Al buio cancels
        switch m {
        case .rest: set(false)
        case .awake: dark ? setDark(false) : set(true)
        case .dark: startCountdown()
        }
    }

    /// Awake at once (the lid can be closed meanwhile), dark after 5 seconds.
    private func startCountdown() {
        if !awake { set(true) }
        guard awake else { return }
        countdown = 5
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, let left = self.countdown else { return }
            if left > 1 { self.countdown = left - 1 } else { self.stopCountdown(); self.setDark(true) }
        }
        RunLoop.main.add(t, forMode: .common)
        countdownTimer = t
    }

    private func stopCountdown() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        countdown = nil
    }

    /// Fixed state for rendered previews: no timer, no system calls.
    init(preview m: Mode, error: String? = nil, countdown: Int? = nil) {
        self.countdown = countdown
        awake = m != .rest
        dark = m == .dark
        self.error = error
    }

    init() {
        // Launch at login is on by default: register once, then the panel switch decides
        if !UserDefaults.standard.bool(forKey: "loginRegistered"), (try? SMAppService.mainApp.register()) != nil {
            UserDefaults.standard.set(true, forKey: "loginRegistered")
        }
        refresh()
        MCP.listen { [weak self] m in
            if m == .dark && self?.countdown != nil { return }  // a repeated request must not cancel
            self?.select(m)
        }
        // ponytail: polling every 3s, catches changes made from the terminal too
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.refresh() }
    }

    func refresh() {
        awake = Self.readAwake()

        // Lid closed while awake: brightness to 0 (no display sleep, so no screen lock); restore on open
        let lidClosed = Self.readLidClosed()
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
        let r = Self.run("/usr/bin/sudo", ["-n", "/usr/bin/pmset", "-a", "disablesleep", on ? "1" : "0"])
        error = r.status == 0 ? nil : "Regola sudo mancante (/etc/sudoers.d/pmset)"
        refresh()
    }

    static func readAwake() -> Bool {
        run("/usr/bin/pmset", ["-g"]).out.split(separator: "\n").first { $0.contains("SleepDisabled") }?
            .split(whereSeparator: \.isWhitespace).last == "1"
    }

    static func readLidClosed() -> Bool {
        run("/usr/sbin/ioreg", ["-r", "-k", "AppleClamshellState", "-d", "4"]).out.contains("\"AppleClamshellState\" = Yes")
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

/// `Moka --mcp`: MCP server over stdio. It never changes anything itself: it asks the menu bar app, then reads the real state.
enum MCP {
    private static let channel = Notification.Name("com.gengiord.moka.select")

    static func listen(_ handler: @escaping (Mode) -> Void) {
        DistributedNotificationCenter.default().addObserver(forName: channel, object: nil, queue: .main) { n in
            (n.object as? String).flatMap(Mode.init(rawValue:)).map(handler)
        }
    }

    private static let modeHelp = "rest: normal sleep when the lid closes. awake: keeps running with the lid closed. dark: like awake, and the screen brightness goes to 0 after a 5 second countdown."
    private static let tools: [[String: Any]] = [
        ["name": "moka_status", "description": "Current mode of the Mac (rest, awake, dark), lid state and screen brightness.",
         "inputSchema": ["type": "object", "properties": [String: Any]()], "annotations": ["readOnlyHint": true]],
        ["name": "moka_set", "description": "Set whether the Mac stays awake with the lid closed. \(modeHelp)",
         "inputSchema": ["type": "object", "required": ["mode"],
                         "properties": ["mode": ["type": "string", "enum": Mode.allCases.map(\.rawValue)]]],
         "annotations": ["destructiveHint": false, "idempotentHint": true]],
    ]

    static func serve() {
        while let line = readLine() {
            guard let msg = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let id = msg["id"], let method = msg["method"] as? String else { continue }  // notifications need no reply
            let params = msg["params"] as? [String: Any] ?? [:]
            var reply: [String: Any] = ["jsonrpc": "2.0", "id": id]
            switch method {
            case "initialize":
                reply["result"] = ["protocolVersion": "2025-11-25", "capabilities": ["tools": [String: Any]()],
                                   "serverInfo": ["name": "moka", "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? "dev"]]
            case "ping": reply["result"] = [String: Any]()
            case "tools/list": reply["result"] = ["tools": tools]
            case "tools/call":
                let (text, ok) = call(params["name"] as? String, params["arguments"] as? [String: Any] ?? [:])
                reply["result"] = ["content": [["type": "text", "text": text]], "isError": !ok]
            default: reply["error"] = ["code": -32601, "message": "Method not found: \(method)"]
            }
            let data = try! JSONSerialization.data(withJSONObject: reply)
            FileHandle.standardOutput.write(data + Data("\n".utf8))
        }
    }

    private static func call(_ tool: String?, _ args: [String: Any]) -> (String, Bool) {
        switch tool {
        case "moka_status": return (status(), true)
        case "moka_set":
            guard let m = (args["mode"] as? String).flatMap(Mode.init(rawValue:)) else { return ("mode must be rest, awake or dark", false) }
            if !appRunning {
                SleepState.run("/usr/bin/open", ["-g", Bundle.main.bundlePath])
                Thread.sleep(forTimeInterval: 2)
            }
            DistributedNotificationCenter.default().postNotificationName(channel, object: m.rawValue, userInfo: nil, deliverImmediately: true)
            for _ in 0..<8 {  // up to 2 s for the app to apply it
                Thread.sleep(forTimeInterval: 0.25)
                let now = current()
                if m == .dark && now == .awake { return ("awake now, screen goes dark in 5 seconds", true) }
                if now == m { return (status(), true) }
            }
            return ("Moka did not switch to \(m.rawValue). Check that the app is running and the sudo rule is installed. \(status())", false)
        default: return ("Unknown tool", false)
        }
    }

    /// The server process has the same executable: only the one without --mcp is the app.
    private static var appRunning: Bool {
        SleepState.run("/usr/bin/pgrep", ["-f", "Moka.app/Contents/MacOS/Moka$"]).status == 0
    }

    private static func current() -> Mode {
        guard SleepState.readAwake() else { return .rest }
        return (Brightness.get() ?? 1) < 0.01 ? .dark : .awake
    }

    private static func status() -> String {
        let b = Brightness.get().map { "\(Int(($0 * 100).rounded()))%" } ?? "unknown"
        return "mode: \(current().rawValue), lid: \(SleepState.readLidClosed() ? "closed" : "open"), brightness: \(b)"
    }
}

struct Panel: View {
    @ObservedObject var state: SleepState
    @State private var atLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        VStack(spacing: 12) {
            Hero(mode: state.mode, countdown: state.countdown)
            HStack(spacing: 6) {
                ForEach(Mode.allCases, id: \.self) { m in
                    ModeButton(mode: m, selected: state.mode == m, countdown: m == .dark ? state.countdown : nil) { state.select(m) }
                }
            }
            if let e = state.error {
                Label(e, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            VStack(spacing: 0) {
                OptionRow(symbol: "laptopcomputer", title: "Buio quando chiudi", isOn: $state.darkOnLid)
                    .disabled(state.mode != .awake)  // asleep or already dark: no effect
                Divider().padding(.leading, 38)
                OptionRow(symbol: "power", title: "Avvia al login", isOn: $atLogin)
            }
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
            .onChange(of: atLogin) { _, on in
                try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
            }
            QuitButton()
        }
        .padding(12)
        .frame(width: 288)
        .animation(.easeOut(duration: 0.25), value: state.mode)
        .animation(.easeOut(duration: 0.25), value: state.countdown)
    }
}

struct Hero: View {
    let mode: Mode
    let countdown: Int?

    private var colors: [Color] {
        switch mode {
        case .rest: [Color(white: 0.42), Color(white: 0.30)]
        case .awake: [Color(red: 0.80, green: 0.42, blue: 0.16), Color(red: 0.42, green: 0.19, blue: 0.09)]
        case .dark: [Color(red: 0.19, green: 0.18, blue: 0.36), Color(red: 0.06, green: 0.06, blue: 0.14)]
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            MokaFilm(mode: mode).frame(width: 112, height: 112)
            VStack(alignment: .leading, spacing: 3) {
                Text(countdown.map { "Al buio fra \($0)" } ?? mode.headline)
                    .contentTransition(.numericText(countsDown: true)).font(.system(size: 16, weight: .semibold, design: .rounded))
                Text(countdown == nil ? mode.detail : "Poi lo schermo si spegne, il Mac lavora").font(.system(size: 12)).opacity(0.85)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(.leading, 4).padding(.trailing, 12).padding(.vertical, 4)
        .background(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}

struct ModeButton: View {
    let mode: Mode
    let selected: Bool
    let countdown: Int?
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: countdown == nil ? mode.symbol : "xmark").font(.system(size: 15, weight: .medium)).frame(height: 18)
                Text(countdown == nil ? mode.title : "Annulla").font(.system(size: 12, weight: selected ? .semibold : .regular))
            }
            .foregroundStyle(selected ? Color.coffee : .primary)
            .frame(maxWidth: .infinity).padding(.vertical, 9)
            .background(selected ? Color.coffee.opacity(0.16) : Color.primary.opacity(hover ? 0.11 : 0.05),
                        in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.coffee.opacity(selected ? 0.7 : 0), lineWidth: 1))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .pointerOnHover($hover)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct OptionRow: View {
    let symbol: String
    let title: String
    @Binding var isOn: Bool
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 20)
            Text(title).font(.system(size: 12))
            Spacer(minLength: 4)
            Toggle(title, isOn: $isOn).toggleStyle(.switch).controlSize(.mini).labelsHidden().tint(.coffee)
        }
        .padding(.horizontal, 10).frame(height: 34)
        .opacity(enabled ? 1 : 0.4)
        .background(Color.primary.opacity(hover && enabled ? 0.05 : 0), in: .rect(cornerRadius: 10))
        .contentShape(.rect)
        .onTapGesture { if enabled { isOn.toggle() } }
        .pointerOnHover($hover, enabled: enabled)
    }
}

struct QuitButton: View {
    @State private var hover = false
    var body: some View {
        Button("Esci da Moka") { NSApp.terminate(nil) }
            .buttonStyle(.plain).font(.system(size: 12))
            .foregroundStyle(hover ? .primary : .secondary)
            .pointerOnHover($hover)
    }
}

/// 3D moka rendered in Blender (art/moka.py): a still at rest, a 2 s loop on the stove otherwise.
/// Hops on every mode change; with Reduce Motion it stays on one frame.
struct MokaFilm: View {
    let mode: Mode
    @Environment(\.accessibilityReduceMotion) private var still

    static let rest = load("rest")
    static let loop = (0..<48).map { load(String(format: "loop-%02d", $0)) }
    static func load(_ name: String) -> NSImage {
        Bundle.main.url(forResource: name, withExtension: "png").flatMap(NSImage.init(contentsOf:)) ?? NSImage()
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 24, paused: still || mode == .rest)) { tl in
            let frame = still ? 6 : Int(tl.date.timeIntervalSinceReferenceDate * 24) % Self.loop.count
            Image(nsImage: mode == .rest ? Self.rest : Self.loop[frame])
                .resizable().interpolation(.high).scaledToFit()
                .colorMultiply(mode == .dark ? Color(red: 0.72, green: 0.74, blue: 1) : .white)
        }
        .keyframeAnimator(initialValue: Hop(), trigger: still ? .rest : mode) { view, hop in
            view.scaleEffect(x: 2 - hop.squash, y: hop.squash, anchor: .bottom).offset(y: hop.lift)
        } keyframes: { _ in
            KeyframeTrack(\.squash) {
                CubicKeyframe(0.86, duration: 0.10)
                CubicKeyframe(1.10, duration: 0.14)
                CubicKeyframe(0.94, duration: 0.14)
                SpringKeyframe(1, duration: 0.35, spring: .bouncy)
            }
            KeyframeTrack(\.lift) {
                CubicKeyframe(0, duration: 0.10)
                CubicKeyframe(-7, duration: 0.14)
                CubicKeyframe(0, duration: 0.14)
            }
        }
        .accessibilityHidden(true)
    }

    private struct Hop { var squash = 1.0; var lift = 0.0 }
}

extension Color {
    static let coffee = Color(nsColor: NSColor(name: nil) {
        $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(red: 0.96, green: 0.62, blue: 0.34, alpha: 1)
            : NSColor(red: 0.66, green: 0.31, blue: 0.09, alpha: 1)
    })
}

extension View {
    func pointerOnHover(_ hover: Binding<Bool>, enabled: Bool = true) -> some View {
        onHover { inside in
            hover.wrappedValue = inside
            (inside && enabled ? NSCursor.pointingHand : NSCursor.arrow).set()
        }
    }
}

// MARK: - Moka drawing, menu bar glyph (24 x 24 grid, y down)

enum MokaArt {
    private static func poly(_ pts: [(Double, Double)]) -> Path {
        var p = Path()
        p.addLines(pts.map { CGPoint(x: $0.0, y: $0.1) })
        p.closeSubpath()
        return p
    }
    static let knob = Path(roundedRect: CGRect(x: 10.6, y: 1.4, width: 2.2, height: 2.2), cornerRadius: 0.8)
    static let lid = poly([(9.6, 3.9), (13.8, 3.9), (16.3, 6.5), (7.1, 6.5)])
    static let top = poly([(4.6, 7.1), (16.5, 7.1), (14.9, 13.2), (8.5, 13.2), (7.3, 9.4)])
    static let belt = Path(roundedRect: CGRect(x: 7.7, y: 13.8, width: 8, height: 1.7), cornerRadius: 0.5)
    static let base = poly([(8.3, 16.1), (15.1, 16.1), (16.9, 22.4), (6.5, 22.4)])
    static let handle: Path = {
        var p = Path()
        p.move(to: CGPoint(x: 16.6, y: 8))
        p.addLine(to: CGPoint(x: 20.6, y: 8))
        p.addLine(to: CGPoint(x: 19.7, y: 13.6))
        return p
    }()

    /// Template image: outline at rest, full when awake, full with a moon in the dark.
    static func menuIcon(_ mode: Mode) -> NSImage {
        let img = NSImage(size: NSSize(width: 19, height: 19), flipped: true) { _ in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            c.scaleBy(x: 19 / 24, y: 19 / 24)
            c.setLineJoin(.round); c.setLineCap(.round)
            c.setLineWidth(1.9)
            c.addPath(handle.cgPath); c.strokePath()
            if mode == .rest {
                var body = Path()
                body.addLines([(9.6, 3.9), (13.8, 3.9), (16.5, 7.1), (14.9, 14.2), (16.9, 22), (6.5, 22), (8.5, 14.2), (7.3, 9.6), (4.9, 7.1), (7.1, 6.6)]
                    .map { CGPoint(x: $0.0, y: $0.1) })
                body.closeSubpath()
                c.setLineWidth(1.5)
                c.addPath(body.cgPath); c.strokePath()
                c.move(to: CGPoint(x: 8.5, y: 14.2)); c.addLine(to: CGPoint(x: 14.9, y: 14.2)); c.strokePath()
                c.addPath(knob.cgPath); c.fillPath()
            } else {
                for p in [knob, lid, top, belt, base] { c.addPath(p.cgPath) }
                c.fillPath()
            }
            if mode == .dark {
                c.addEllipse(in: CGRect(x: 17.6, y: 15.4, width: 6.2, height: 6.2)); c.fillPath()
                c.setBlendMode(.clear)
                c.addEllipse(in: CGRect(x: 19.8, y: 14.2, width: 5.4, height: 5.4)); c.fillPath()
            }
            return true
        }
        img.isTemplate = true
        return img
    }
}

struct AppIcon: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 185, style: .continuous)
            .fill(LinearGradient(colors: [Color(red: 0.93, green: 0.55, blue: 0.24), Color(red: 0.47, green: 0.20, blue: 0.09)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay(Image(nsImage: MokaFilm.load("icon")).resizable().frame(width: 860, height: 860).shadow(color: .black.opacity(0.3), radius: 20, y: 14).offset(x: -14, y: 14))
            .frame(width: 824, height: 824)
            .frame(width: 1024, height: 1024)
    }
}

@MainActor
enum Render {
    private static func save(_ rep: NSBitmapImageRep?, _ path: String) {
        guard let data = rep?.representation(using: .png, properties: [:]) else { fatalError("cannot render \(path)") }
        try! data.write(to: URL(fileURLWithPath: path))
    }

    static func iconset(_ dir: String) {
        for pt in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let r = ImageRenderer(content: AppIcon())
                r.scale = Double(pt * scale) / 1024
                save(r.cgImage.map(NSBitmapImageRep.init(cgImage:)), "\(dir)/icon_\(pt)x\(pt)\(scale == 2 ? "@2x" : "").png")
            }
        }
    }

    static func previews(_ dir: String) {
        _ = NSApplication.shared
        for look in [NSAppearance.Name.aqua, .darkAqua] {
            let bg = look == .aqua ? Color(white: 0.95) : Color(white: 0.16)
            let view = HStack(alignment: .top, spacing: 16) {
                ForEach(Mode.allCases, id: \.self) { m in
                    VStack(spacing: 10) {
                        Image(nsImage: MokaArt.menuIcon(m)).foregroundStyle(.primary)
                        Panel(state: SleepState(preview: m, error: m == .dark ? "Regola sudo mancante" : nil))
                    }
                }
                VStack(spacing: 10) {
                    Image(nsImage: MokaArt.menuIcon(.awake)).foregroundStyle(.primary)
                    Panel(state: SleepState(preview: .awake, countdown: 5))
                }
            }.padding(16).background(bg)
            let host = NSHostingView(rootView: view)
            host.frame = CGRect(origin: .zero, size: host.fittingSize)
            let win = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
            win.appearance = NSAppearance(named: look)
            win.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)
            if let rep { host.cacheDisplay(in: host.bounds, to: rep) }
            save(rep, "\(dir)/panel-\(look == .aqua ? "light" : "dark").png")
        }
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

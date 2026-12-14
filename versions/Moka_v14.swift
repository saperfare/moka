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
                .accessibilityLabel("mokabar, \(state.mode.title)")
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
            return ("mokabar did not switch to \(m.rawValue). Check that the app is running and the sudo rule is installed. \(status())", false)
        default: return ("Unknown tool", false)
        }
    }

    /// The server process has the same executable: only the one without --mcp is the app.
    private static var appRunning: Bool {
        SleepState.run("/usr/bin/pgrep", ["-f", "mokabar.app/Contents/MacOS/mokabar$"]).status == 0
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
    @Namespace private var pill
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(spacing: 12) {
            Hero(mode: state.mode, countdown: state.countdown)
            HStack(spacing: 2) {
                ForEach(Mode.allCases, id: \.self) { m in
                    ModeButton(mode: m, selected: state.mode == m, counting: m == .dark && state.countdown != nil, pill: pill) { state.select(m) }
                }
            }
            .padding(3)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
            if let e = state.error {
                Label(e, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
            }
            VStack(spacing: 0) {
                if state.mode == .awake {  // asleep or already dark: no effect
                    VStack(spacing: 0) {
                        OptionRow(symbol: "laptopcomputer", title: "Buio quando chiudi", isOn: $state.darkOnLid)
                        Divider().padding(.leading, 38)
                    }
                    .transition(.opacity)
                }
                OptionRow(symbol: "power", title: "Avvia al login", isOn: $atLogin)
            }
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
            .clipShape(.rect(cornerRadius: 10))
            .onChange(of: atLogin) { _, on in
                try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
            }
            QuitButton()
        }
        .padding(12)
        .frame(width: 288)
        .animation(still ? nil : .spring(duration: 0.38, bounce: 0.22), value: state.mode)
        .animation(still ? nil : .easeInOut(duration: 0.6), value: state.countdown)
    }
}

struct Hero: View {
    let mode: Mode
    let countdown: Int?

    /// 0 = day, 1 = night. Night falls second by second during the countdown.
    private var night: Double {
        mode == .dark ? 1 : countdown.map { Double(5 - $0) / 5 } ?? 0
    }

    var body: some View {
        HStack(spacing: 6) {
            MokaFilm(mode: mode).frame(width: 112, height: 112)
            VStack(alignment: .leading, spacing: 3) {
                Text(countdown.map { "Al buio fra \($0)" } ?? mode.headline)
                    .contentTransition(.numericText(countsDown: true))
                    .font(.system(size: 16, weight: .semibold, design: .rounded)).monospacedDigit()
                Text(countdown == nil ? mode.detail : "Poi lo schermo si spegne, il Mac lavora").font(.system(size: 12)).opacity(0.85)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .id(countdown == nil ? mode.rawValue : "countdown")
            .transition(.blurReplace)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(.leading, 4).padding(.trailing, 12).padding(.vertical, 4)
        .background {
            ZStack {
                gradient(Color(white: 0.42), Color(white: 0.30))
                ZStack {
                    gradient(Color(red: 0.80, green: 0.42, blue: 0.16), Color(red: 0.42, green: 0.19, blue: 0.09))
                    Embers()
                }
                .opacity(mode == .rest ? 0 : 1)
                ZStack {
                    gradient(Color(red: 0.05, green: 0.06, blue: 0.17), Color(red: 0.22, green: 0.17, blue: 0.40))
                    NightSky()
                }
                .opacity(night)
            }
        }
        .clipShape(.rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    private func gradient(_ a: Color, _ b: Color) -> LinearGradient {
        LinearGradient(colors: [a, b], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// Fixed pseudo random numbers in 0..<1, so that stars and embers keep their place between frames.
private func noise(_ i: Int, _ salt: Int) -> Double {
    let x = sin(Double(i * 127 + salt * 311)) * 43758.5453
    return x - x.rounded(.down)
}

/// Twinkling stars, a crescent moon and a shooting star every 8 seconds.
struct NightSky: View {
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 24, paused: still)) { tl in
            let t = still ? 1 : tl.date.timeIntervalSinceReferenceDate
            Canvas { c, size in
                for i in 0..<46 {
                    let p = CGPoint(x: noise(i, 1) * size.width, y: noise(i, 2) * size.height)
                    let twinkle = 0.5 + 0.5 * sin(t * (0.8 + noise(i, 3) * 1.8) + noise(i, 4) * 6.28)
                    let radius = 0.45 + pow(noise(i, 5), 3) * 1.1
                    let dim = p.x > 115 && p.y > 34 && p.y < 90 ? 0.35 : 1  // quieter behind the text
                    c.opacity = (0.25 + 0.75 * twinkle) * dim
                    c.fill(Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)), with: .color(.white))
                    if radius > 1.1 && dim == 1 {  // the biggest ones sparkle
                        let arm = 2.2 + 2.2 * twinkle
                        var cross = Path()
                        cross.move(to: CGPoint(x: p.x - arm, y: p.y)); cross.addLine(to: CGPoint(x: p.x + arm, y: p.y))
                        cross.move(to: CGPoint(x: p.x, y: p.y - arm)); cross.addLine(to: CGPoint(x: p.x, y: p.y + arm))
                        c.stroke(cross, with: .color(.white.opacity(0.7)), lineWidth: 0.5)
                    }
                }
                c.opacity = 1
                let moon = CGPoint(x: size.width - 24, y: 21)
                c.fill(Path(ellipseIn: CGRect(x: moon.x - 26, y: moon.y - 26, width: 52, height: 52)),
                       with: .radialGradient(Gradient(colors: [.white.opacity(0.22), .clear]), center: moon, startRadius: 4, endRadius: 26))
                c.drawLayer { l in
                    l.fill(Path(ellipseIn: CGRect(x: moon.x - 9, y: moon.y - 9, width: 18, height: 18)), with: .color(Color(red: 1, green: 0.95, blue: 0.82)))
                    l.blendMode = .destinationOut
                    l.fill(Path(ellipseIn: CGRect(x: moon.x - 13.5, y: moon.y - 11.5, width: 17, height: 17)), with: .color(.black))
                }
                let cycle = t.truncatingRemainder(dividingBy: 8) / 0.8
                if cycle < 1 && !still {
                    let head = CGPoint(x: size.width * (0.42 + 0.36 * cycle), y: 6 + 24 * cycle)
                    let tail = CGPoint(x: head.x - 30, y: head.y - 8)
                    c.opacity = sin(cycle * .pi)
                    c.stroke(Path { $0.move(to: tail); $0.addLine(to: head) },
                             with: .linearGradient(Gradient(colors: [.clear, .white]), startPoint: tail, endPoint: head),
                             style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
                }
            }
        }
    }
}

/// Glow of the stove, breathing, with a few sparks going up.
struct Embers: View {
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 24, paused: still)) { tl in
            let t = still ? 1 : tl.date.timeIntervalSinceReferenceDate
            Canvas { c, size in
                let fire = CGPoint(x: 60, y: size.height - 14)
                let glow = 88 + 8 * sin(t * 2.6)
                c.fill(Path(CGRect(origin: .zero, size: size)),
                       with: .radialGradient(Gradient(colors: [Color(red: 1, green: 0.72, blue: 0.32).opacity(0.6), .clear]),
                                             center: fire, startRadius: 0, endRadius: glow))
                for i in 0..<12 where !still {
                    let life = (t / (2.4 + noise(i, 7) * 2) + noise(i, 8)).truncatingRemainder(dividingBy: 1)
                    let x = fire.x + (noise(i, 9) - 0.5) * 110 + sin(t * 1.5 + Double(i)) * 5
                    let r = 1.3 * (1 - life * 0.6)
                    c.opacity = sin(life * .pi) * 0.85
                    c.fill(Path(ellipseIn: CGRect(x: x - r, y: size.height * (1 - life) - r, width: r * 2, height: r * 2)),
                           with: .color(Color(red: 1, green: 0.85, blue: 0.5)))
                }
            }
        }
    }
}

struct ModeButton: View {
    let mode: Mode
    let selected: Bool
    let counting: Bool
    let pill: Namespace.ID
    let action: () -> Void
    @State private var hover = false
    @State private var bounce = 0

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                ZStack {
                    if counting { CountdownRing() }
                    Image(systemName: counting ? "xmark" : mode.symbol)
                        .font(.system(size: counting ? 9 : 15, weight: counting ? .bold : .medium))
                        .contentTransition(.symbolEffect(.replace))
                        .symbolEffect(.bounce, value: bounce)
                }
                .frame(height: 22)
                Text(counting ? "Annulla" : mode.title).font(.system(size: 12, weight: selected ? .semibold : .regular))
            }
            .foregroundStyle(selected || counting ? Color.coffee : .primary)
            .frame(maxWidth: .infinity).padding(.vertical, 7)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 10).fill(Color.coffee.opacity(0.16))
                        .strokeBorder(Color.coffee.opacity(0.7), lineWidth: 1)
                        .matchedGeometryEffect(id: "pill", in: pill)
                } else {
                    RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(hover ? 0.08 : 0))
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(Press())
        .pointerOnHover($hover)
        .animation(.easeOut(duration: 0.15), value: hover)
        .onChange(of: selected) { _, on in if on { bounce += 1 } }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Empties in the 5 seconds before the dark.
struct CountdownRing: View {
    @State private var left = 1.0
    var body: some View {
        Circle().stroke(Color.coffee.opacity(0.25), lineWidth: 2)
            .overlay(Circle().trim(from: 0, to: left).stroke(Color.coffee, style: StrokeStyle(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90)))
            .frame(width: 20, height: 20)
            .onAppear { withAnimation(.linear(duration: 5)) { left = 0 } }
    }
}

struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.spring(duration: 0.25, bounce: 0.4), value: configuration.isPressed)
    }
}

struct OptionRow: View {
    let symbol: String
    let title: String
    @Binding var isOn: Bool
    @State private var hover = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(isOn ? Color.coffee : .secondary).frame(width: 20)
            Text(title).font(.system(size: 12))
            Spacer(minLength: 4)
            Toggle(title, isOn: $isOn).toggleStyle(.switch).controlSize(.mini).labelsHidden().tint(.coffee)
        }
        .padding(.horizontal, 10).frame(height: 34)
        .animation(.easeOut(duration: 0.15), value: hover)
        .animation(.easeOut(duration: 0.2), value: isOn)
        .background(Color.primary.opacity(hover ? 0.05 : 0), in: .rect(cornerRadius: 10))
        .contentShape(.rect)
        .onTapGesture { isOn.toggle() }
        .pointerOnHover($hover)
    }
}

struct QuitButton: View {
    @State private var hover = false
    var body: some View {
        Button("Esci da mokabar") { NSApp.terminate(nil) }
            .buttonStyle(Press()).font(.system(size: 12))
            .foregroundStyle(hover ? .primary : .secondary)
            .pointerOnHover($hover)
    }
}

/// 3D moka rendered in Blender (art/moka.py): a still at rest, a 2 s loop on the stove otherwise.
/// Hops on every mode change and when the pointer reaches it; with Reduce Motion it stays on one frame.
struct MokaFilm: View {
    let mode: Mode
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var pokes = 0

    static let gurgle: NSSound? = {
        let s = Bundle.main.url(forResource: "gurgle", withExtension: "wav").flatMap { NSSound(contentsOf: $0, byReference: true) }
        s?.loops = true
        return s
    }()
    static let closed = Bundle.main.url(forResource: "closed", withExtension: "wav").flatMap { NSSound(contentsOf: $0, byReference: true) }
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
        .keyframeAnimator(initialValue: Hop(), trigger: still ? "" : "\(mode)\(pokes)") { view, hop in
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
        .onHover { inside in
            Self.gurgle?.stop()
            guard inside else { return }
            pokes += 1
            // closed moka: one tap; on the stove: gurgle loops until the pointer leaves
            if mode == .rest { Self.closed?.stop(); Self.closed?.play() } else { Self.gurgle?.play() }
        }
        .onChange(of: mode) { Self.gurgle?.stop() }
        .onDisappear { Self.gurgle?.stop() }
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
    func pointerOnHover(_ hover: Binding<Bool>) -> some View {
        onHover { inside in
            hover.wrappedValue = inside
            (inside ? NSCursor.pointingHand : NSCursor.arrow).set()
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
                    Panel(state: SleepState(preview: .awake, countdown: 2))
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

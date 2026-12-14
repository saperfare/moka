import Foundation

/// `mokabar <command>` from the terminal (and from the Raycast script commands).
enum CLI {
    static let help = """
    mokabar: keep the Mac awake with the lid closed

    usage: mokabar <command> [--json]

      awake, on     stay awake with the lid closed
      dark          awake, screen brightness to 0 after 5 seconds
      rest, off     normal sleep
      toggle        rest if awake or dark, awake otherwise
      status        current mode, lid and brightness
      version       app version
      mcp           MCP server over stdio (same as --mcp)

    Exit code 0 when the mode was applied, 1 otherwise.
    """

    static let aliases: [String: Mode] = ["awake": .awake, "on": .awake, "dark": .dark, "rest": .rest, "off": .rest]

    /// Returns the exit code.
    static func run(_ args: [String]) -> Int32 {
        let json = args.contains("--json")
        let words = args.filter { !$0.hasPrefix("--") }
        guard let cmd = words.first?.lowercased() else { print(help); return 0 }
        let target: Mode
        switch cmd {
        case "status":
            print(json ? Engine.statusJSON() : Engine.status())
            return 0
        case "help", "-h": print(help); return 0
        case "version", "-v": print(Engine.version); return 0
        case "toggle": target = Engine.current() == .rest ? .awake : .rest
        default:
            guard let m = aliases[cmd] else {
                FileHandle.standardError.write(Data("unknown command: \(cmd)\n\n\(help)\n".utf8))
                return 2
            }
            target = m
        }
        let (text, ok) = Remote.request(target)
        print(json ? Engine.statusJSON() : text)
        return ok ? 0 : 1
    }
}

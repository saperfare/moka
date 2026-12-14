import Foundation

/// One executable, several interfaces over the same engine (Core.swift):
/// menu bar app (no arguments, launched by macOS), CLI (`mokabar <command>`), MCP server (`mokabar --mcp`).
@main
enum Main {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        // Used by build.sh to draw the app icon, and to check the panel without opening it
        if let i = args.firstIndex(of: "--iconset"), i + 1 < args.count { return Render.iconset(args[i + 1]) }
        if let i = args.firstIndex(of: "--preview"), i + 1 < args.count { return Render.previews(args[i + 1]) }
        if args.contains("--mcp") || args.first == "mcp" { return MCP.serve() }
        // macOS launches the app through launchd (parent pid 1), maybe with -psn_; anything else is the CLI
        let cli = args.filter { !$0.hasPrefix("-psn") }
        if !cli.isEmpty || getppid() != 1 { exit(CLI.run(cli)) }
        MokaApp.main()
    }
}

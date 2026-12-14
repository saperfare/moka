import Foundation

/// `mokabar --mcp`: MCP server over stdio. Tool names stay moka_* so existing Claude setups keep working.
enum MCP {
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
                                   "serverInfo": ["name": "mokabar", "version": Engine.version]]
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
        case "moka_status": return (Engine.status(), true)
        case "moka_set":
            guard let m = (args["mode"] as? String).flatMap(Mode.init(rawValue:)) else { return ("mode must be rest, awake or dark", false) }
            return Remote.request(m)
        default: return ("Unknown tool", false)
        }
    }
}

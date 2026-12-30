import Foundation

/// What to send back for a request.
nonisolated enum MCPReply: Equatable, Sendable {
    /// A JSON-RPC answer, as the body of a 200.
    case json(Data)
    /// Nothing to say (a notification, or an answer from the client): a 202 with no body.
    case accepted
}

/// MCP over JSON-RPC, as far as a server of tools and prompts needs it, with no transport in it: the Mac app puts it behind HTTP, and a
/// test calls it with bytes. It keeps no session (every request stands alone), so a restart, a second tunnel or a retry loses nothing.
actor MCPServer {
    static let supportedVersions = ["2025-11-25", "2025-06-18", "2025-03-26"]

    private let workspace: MCPWorkspace
    private let toolbox: MCPToolbox
    private let serverVersion: String
    private let onEvent: @Sendable (MCPEvent) -> Void

    init(workspace: MCPWorkspace, serverVersion: String, onEvent: @escaping @Sendable (MCPEvent) -> Void = { _ in }) {
        self.workspace = workspace
        toolbox = MCPToolbox(workspace: workspace)
        self.serverVersion = serverVersion
        self.onEvent = onEvent
    }

    func handle(_ body: Data, as principal: MCPPrincipal) async -> MCPReply {
        guard let message = JSONValue.parse(body) else { return error(id: .null, code: -32700, "The request is not JSON.") }
        guard message.object != nil else { return error(id: .null, code: -32600, "Send one request at a time.") }
        let id = message["id"]
        guard let method = message["method"]?.string else {
            return id == nil || message["result"] != nil || message["error"] != nil ? .accepted : error(id: id ?? .null, code: -32600, "The request has no method.")
        }
        guard let id else { return .accepted }   // a notification (`notifications/initialized`, `notifications/cancelled`)
        let params = message["params"] ?? [:]

        switch method {
        case "initialize":
            let client = [params["clientInfo"]?["name"]?.string, params["clientInfo"]?["version"]?.string].compactMap { $0 }.joined(separator: " ")
            record("initialize", "connected" + (client.isEmpty ? "" : " (\(client.prefix(60)))"), by: principal)
            return reply(id, await initialize(params))
        case "ping": return reply(id, [:])
        case "tools/list":
            let tools = MCPToolbox.tools(for: principal.scope)
            record("tools/list", "asked for the tools: \(tools.count) offered", by: principal)
            return reply(id, ["tools": .array(tools.map(\.json))])
        case "tools/call": return reply(id, await call(params, as: principal))
        case "prompts/list": return reply(id, listPrompts())
        case "prompts/get": return reply(id, await getPrompt(params))
        case "resources/list": return reply(id, ["resources": []])
        case "resources/templates/list": return reply(id, ["resourceTemplates": []])
        default: return error(id: id, code: -32601, "“\(method)” is not supported.")
        }
    }

    private func record(_ tool: String, _ summary: String, by principal: MCPPrincipal, isError: Bool = false) {
        onEvent(MCPEvent(date: workspace.now(), connection: principal.label, tool: tool, summary: summary, isError: isError))
    }

    // MARK: Methods

    private func initialize(_ params: JSONValue) async -> JSONValue {
        let asked = params["protocolVersion"]?.string ?? ""
        let version = Self.supportedVersions.contains(asked) ? asked : Self.supportedVersions[0]
        let index = await workspace.index(), settings = await workspace.settings()
        let general = MCPInstructions.general(in: index, folder: settings.instructionsFolder, root: workspace.root)
        return [
            "protocolVersion": .string(version),
            "capabilities": ["tools": ["listChanged": false], "prompts": ["listChanged": false]],
            "serverInfo": ["name": "noahos", "title": "NoahOS", "version": .string(serverVersion)],
            "instructions": .string(MCPInstructions.summary(general: general)),
        ]
    }

    private func call(_ params: JSONValue, as principal: MCPPrincipal) async -> JSONValue {
        guard let name = params["name"]?.string else { return Self.toolAnswer(.failure("The request names no tool.")) }
        let result = await toolbox.call(name, params["arguments"] ?? [:], as: principal)
        record(name, result.summary, by: principal, isError: result.isError)
        return Self.toolAnswer(result)
    }

    /// A tool's answer as MCP has it: text for the model to read (JSON, indented), flagged when it is an error.
    private static func toolAnswer(_ result: MCPToolResult) -> JSONValue {
        ["content": [["type": "text", "text": .string(result.value.prettyText())]], "isError": .bool(result.isError)]
    }

    private func listPrompts() -> JSONValue {
        ["prompts": [["name": "noahos_instructions", "title": "NoahOS instructions", "description": "How to work with NoahOS, in general or for one workflow.",
                      "arguments": [["name": "topic", "description": "A workflow, such as “Goals review”. Leave out for the general instructions.", "required": false]]]]]
    }

    private func getPrompt(_ params: JSONValue) async -> JSONValue {
        let index = await workspace.index(), settings = await workspace.settings()
        var text = MCPInstructions.general(in: index, folder: settings.instructionsFolder, root: workspace.root)
        if let topic = params["arguments"]?["topic"]?.string, !topic.isEmpty,
           let found = MCPInstructions.topic(topic, in: index, folder: settings.instructionsFolder, root: workspace.root) {
            text += "\n\n---\n\n" + found.text
        }
        return ["description": "How to work with NoahOS", "messages": [["role": "user", "content": ["type": "text", "text": .string(text)]]]]
    }

    // MARK: Answers

    private func reply(_ id: JSONValue, _ result: JSONValue) -> MCPReply {
        .json(JSONValue.object(["jsonrpc": "2.0", "id": id, "result": result]).data())
    }

    private func error(id: JSONValue, code: Int, _ message: String) -> MCPReply {
        .json(JSONValue.object(["jsonrpc": "2.0", "id": id, "error": ["code": .int(code), "message": .string(message)]]).data())
    }
}

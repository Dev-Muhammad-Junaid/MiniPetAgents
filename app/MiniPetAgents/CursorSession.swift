import Foundation

final class CursorSession: OneShotSession {
    /// Every event carries it, and the next message continues with it.
    private var chatId: String?
    /// Whether anything has been said since the last message was sent.
    private var hasSpoken = false

    convenience init() { self.init(.cursor) }

    /// The message comes after "--", or one that starts with a dash would be
    /// read as a flag.
    override func arguments(for message: String) -> [String] {
        hasSpoken = false
        let allowed = switch access {
        case .ask:   ["--mode", "ask"]
        case .edits: ["--force", "--sandbox", "enabled"]
        case .full:  ["--force"]
        }
        return ["-p", "--output-format", "stream-json"] + allowed + (chatId.map { ["--resume", $0] } ?? [])
            + (model.map { ["--model", $0] } ?? []) + ["--", message]
    }

    override func listModels(completion: @escaping ([String]) -> Void) {
        guard let path = ShellEnvironment.find(provider.binaryCandidates) else { return completion([]) }
        captureModelList(binaryPath: path, arguments: ["--list-models"], environment: ShellEnvironment.processEnvironment(), completion: completion)
    }

    override func parseLine(_ line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        guard let data = trimmed.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            // Plain-text line — stream directly.
            history.append(AgentMessage(role: .assistant, text: trimmed))
            onText?(trimmed)
            return
        }

        if let sid = json["session_id"] as? String, !sid.isEmpty {
            chatId = sid
        }

        let type = json["type"] as? String ?? ""
        switch type {
        case "system":
            if json["subtype"] as? String == "init" {
                onSessionReady?()
                if let cmds = json["slash_commands"] as? [String], !cmds.isEmpty {
                    onProviderCommands?(cmds)
                }
            }

        case "assistant":
            // Claude-compatible shape: message.content is an array of blocks.
            if let message = json["message"] as? [String: Any],
               let content = message["content"] as? [[String: Any]] {
                for block in content {
                    if block["type"] as? String == "text", let text = block["text"] as? String, !text.isEmpty {
                        hasSpoken = true
                        history.append(AgentMessage(role: .assistant, text: text))
                        onText?(text)
                    }
                }
            }

        case "user":
            break // echo of our own prompt

        case "tool_call":
            let subtype = json["subtype"] as? String ?? ""
            guard let toolCall = json["tool_call"] as? [String: Any],
                  let (name, payload) = toolCall.first(where: { $0.value is [String: Any] })
                    .map({ ($0.key, $0.value as? [String: Any] ?? [:]) }) else { break }
            let toolName = prettyToolName(name)
            if subtype == "started" {
                let args = payload["args"] as? [String: Any] ?? [:]
                let summary = args["command"] as? String
                    ?? args["path"] as? String
                    ?? args["pattern"] as? String
                    ?? args["globPattern"] as? String
                    ?? args.keys.sorted().prefix(3).joined(separator: ", ")
                history.append(AgentMessage(role: .toolUse, text: "\(toolName): \(summary)"))
                onToolUse?(toolName, args)
            } else if subtype == "completed" {
                let result = payload["result"] as? [String: Any] ?? [:]
                let isError = result["success"] == nil && !result.isEmpty
                let summary = isError ? "\(toolName) failed" : toolName
                history.append(AgentMessage(role: .toolResult, text: isError ? "ERROR: \(summary)" : summary))
                onToolResult?(summary, isError)
            }

        case "result":
            // The result repeats everything already said this turn, joined up.
            if let text = json["result"] as? String, !text.isEmpty, !hasSpoken {
                if json["is_error"] as? Bool == true { fail(text) } else {
                    history.append(AgentMessage(role: .assistant, text: text))
                    onText?(text)
                }
            }
            if let usage = json["usage"] as? [String: Any],
               let spent = TurnUsage.reported(
                    inputTokens: usage["input_tokens"] as? Int ?? usage["inputTokens"] as? Int,
                    outputTokens: usage["output_tokens"] as? Int ?? usage["outputTokens"] as? Int,
                    costUSD: json["total_cost_usd"] as? Double) {
                onUsage?(spent)
            }
            finish()

        case "error":
            fail(json["message"] as? String ?? json["error"] as? String ?? trimmed)

        default:
            break // ignore unknown structured events instead of dumping raw JSON
        }
    }

    private func prettyToolName(_ key: String) -> String {
        // "shellToolCall" -> "Shell", "readToolCall" -> "Read", etc.
        var name = key
        if name.hasSuffix("ToolCall") { name = String(name.dropLast("ToolCall".count)) }
        return name.prefix(1).uppercased() + name.dropFirst()
    }
}

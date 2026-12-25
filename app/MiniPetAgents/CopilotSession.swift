import Foundation

final class CopilotSession: OneShotSession {
    /// Naming the conversation keeps it this pet's own. "--continue" picks up
    /// whichever ran last, which may be another pet's, or the user's.
    private let newId = UUID().uuidString.lowercased()

    convenience init() { self.init(.copilot) }

    /// With nobody at a terminal, Copilot refuses any tool it was not given.
    override func arguments(for message: String) -> [String] {
        let allowed = switch access {
        case .ask:   [String]()
        case .edits: ["--allow-tool=write"]
        case .full:  ["--allow-all"]
        }
        return ["-p", message, "--resume=\(resumeId ?? newId)", "--output-format", "json"] + allowed + (model.map { ["--model", $0] } ?? [])
    }

    override func parseLine(_ line: String) {
        guard let json = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { return }

        // Skip ephemeral events, but still handle streaming deltas
        if json["ephemeral"] as? Bool == true {
            let type = json["type"] as? String ?? ""
            if type == "assistant.message_delta",
               let data = json["data"] as? [String: Any],
               let delta = data["deltaContent"] as? String, !delta.isEmpty {
                onText?(delta)
            }
            return
        }

        let type = json["type"] as? String ?? ""
        let data = json["data"] as? [String: Any] ?? [:]

        switch type {
        case "assistant.message":
            resumeId = resumeId ?? newId
            let content = data["content"] as? String ?? ""
            if !content.isEmpty {
                history.append(AgentMessage(role: .assistant, text: content))
            }

        // Copilot ends a "turn" after every step it takes. The request as a
        // whole is over when the session goes idle, or when the CLI exits.
        case "session.idle":
            finish()

        case "result":
            finish()

        case "tool.execution_start", "assistant.tool_call":
            let toolName = data["toolName"] as? String ?? data["name"] as? String ?? data["tool"] as? String ?? "Tool"
            let input = data["input"] as? [String: Any] ?? data["arguments"] as? [String: Any] ?? [:]
            let command = input["command"] as? String ?? ""
            let displayName = command.isEmpty ? toolName : "Bash"
            let summary = command.isEmpty ? toolName : command
            history.append(AgentMessage(role: .toolUse, text: "\(displayName): \(summary)"))
            onToolUse?(displayName, input)

        case "tool.execution_complete", "assistant.tool_result":
            let output = data["output"] as? String ?? data["result"] as? String
                ?? (data["result"] as? [String: Any])?["content"] as? String
                ?? (data["error"] as? [String: Any])?["message"] as? String ?? ""
            let isError = (data["success"] as? Bool).map(!) ?? (data["is_error"] as? Bool) ?? (data["status"] as? String == "error")
            let summary = String(output.prefix(80))
            history.append(AgentMessage(role: .toolResult, text: isError ? "ERROR: \(summary)" : summary))
            onToolResult?(summary, isError)

        case "session.error", "error":
            fail(data["message"] as? String ?? data["error"] as? String ?? "Copilot ran into a problem.")

        default:
            break
        }
    }
}

import Foundation

final class CodexSession: OneShotSession {
    /// Naming the conversation keeps it this pet's own. "resume --last" picks up
    /// whichever ran last, which may be another pet's.
    private var threadId: String?

    convenience init() { self.init(.codex) }

    /// `codex exec resume` knows fewer flags than `codex exec`, and stops at one
    /// it doesn't know. Both take the sandbox as a setting, so that is how it is
    /// given. The message comes after "--", or one that starts with a dash would
    /// be read as a flag.
    override func arguments(for message: String) -> [String] {
        let sandbox = switch access {
        case .ask:   "read-only"
        case .edits: "workspace-write"
        case .full:  "danger-full-access"
        }
        return ["exec"] + (threadId.map { ["resume", $0] } ?? [])
            + ["--json", "--skip-git-repo-check", "-c", "sandbox_mode=\"\(sandbox)\""]
            + (model.map { ["--model", $0] } ?? []) + ["--", message]
    }

    override func parseLine(_ line: String) {
        guard let data = line.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }

        let type = json["type"] as? String ?? ""

        switch type {
        case "thread.started":
            if let tid = json["thread_id"] as? String, !tid.isEmpty {
                threadId = tid
            }

        case "item.started":
            if let item = json["item"] as? [String: Any] {
                let itemType = item["type"] as? String ?? ""
                if itemType == "command_execution" {
                    let command = item["command"] as? String ?? ""
                    history.append(AgentMessage(role: .toolUse, text: "Bash: \(command)"))
                    onToolUse?("Bash", ["command": command])
                } else if itemType == "mcp_tool_call" || itemType == "web_search" {
                    let isSearch = itemType == "web_search"
                    let what = (isSearch ? item["query"] : item["tool"]) as? String ?? ""
                    let tool = isSearch ? "WebSearch" : (item["server"] as? String ?? "Tool")
                    history.append(AgentMessage(role: .toolUse, text: "\(tool): \(what)"))
                    onToolUse?(tool, isSearch ? ["query": what] : ["description": what])
                }
            }

        case "item.completed":
            if let item = json["item"] as? [String: Any] {
                let itemType = item["type"] as? String ?? ""
                switch itemType {
                case "agent_message":
                    let text = item["text"] as? String ?? ""
                    if !text.isEmpty {
                        history.append(AgentMessage(role: .assistant, text: text))
                        onText?(text)
                    }
                case "command_execution":
                    let status = item["status"] as? String ?? ""
                    let command = item["command"] as? String ?? ""
                    let isError = status == "failed" || status == "declined"
                    let summary = (status == "declined" ? "Not allowed: " : "") + (command.isEmpty ? status : String(command.prefix(80)))
                    history.append(AgentMessage(role: .toolResult, text: isError ? "ERROR: \(summary)" : summary))
                    onToolResult?(summary, isError)
                case "file_change":
                    let isError = ["failed", "declined"].contains(item["status"] as? String ?? "")
                    for change in item["changes"] as? [[String: Any]] ?? [] {
                        guard let path = change["path"] as? String else { continue }
                        let tool = change["kind"] as? String == "add" ? "Write" : "Edit"
                        history.append(AgentMessage(role: .toolUse, text: "\(tool): \(path)"))
                        onToolUse?(tool, ["file_path": path])
                        history.append(AgentMessage(role: .toolResult, text: isError ? "ERROR: \(path)" : path))
                        onToolResult?(path, isError)
                    }
                case "mcp_tool_call", "web_search":
                    let failed = item["status"] as? String == "failed"
                    onToolResult?(item["tool"] as? String ?? item["query"] as? String ?? itemType, failed)
                default:
                    break
                }
            }

        case "turn.completed":
            if let usage = json["usage"] as? [String: Any],
               let spent = TurnUsage.reported(inputTokens: usage["input_tokens"] as? Int,
                                          outputTokens: usage["output_tokens"] as? Int,
                                          costUSD: nil) {
                onUsage?(spent)
            }
            finish()

        case "turn.failed":
            fail((json["error"] as? [String: Any])?["message"] as? String ?? json["message"] as? String ?? "Codex could not finish.")
            finish()

        case "error":
            fail(json["message"] as? String ?? json["error"] as? String ?? "Codex ran into a problem.")

        default:
            break
        }
    }
}

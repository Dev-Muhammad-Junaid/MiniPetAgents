import Foundation

/// Claude keeps running between messages, and asks before it acts.
final class ClaudeSession: AgentSession {
    /// Text already arrived in pieces, so the finished copy must be skipped.
    private var sawDelta = false
    /// A turn was cancelled and its closing `result` is still on the way.
    private var ignoreNextResult = false
    /// The last message, with what was attached to it.
    private var question: [[String: Any]] = []

    convenience init() { self.init(.claude) }

    override func found() {
        var args = ["-p", "--output-format", "stream-json", "--input-format", "stream-json", "--verbose", "--include-partial-messages"]
        // "stdio" sends permission questions down the same pipe as everything
        // else. It is how Anthropic's own Agent SDK does it.
        switch access {
        case .ask:   args += ["--permission-mode", "default", "--permission-prompt-tool", "stdio"]
        case .edits: args += ["--permission-mode", "acceptEdits", "--permission-prompt-tool", "stdio"]
        case .full:  args += ["--dangerously-skip-permissions"]
        }
        if let model { args += ["--model", model] }
        if let resumeId { args += ["--resume", resumeId] }
        isRunning = launch(args, takesInput: true)
    }

    override func again() {
        found()
        if isBusy { ask() }
    }

    private func ask() {
        let content = (recap.isEmpty ? [] : [["type": "text", "text": recap]]) + question
        process?.write(["type": "user", "message": ["role": "user", "content": content] as [String: Any]])
    }

    override func send(message: String, attachments: [ChatAttachment] = []) {
        guard isRunning else { return }
        isBusy = true
        sawDelta = false
        history.append(AgentMessage(role: .user, text: message))
        question = attachments.map { file -> [String: Any] in
            switch file.kind {
            case .image(_, let png):
                return ["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": png.base64EncodedString()]]
            case .text(let content):
                return ["type": "text", "text": "[\(file.filename)]\n\(content)"]
            }
        } + [["type": "text", "text": message]]
        ask()
    }

    override func answer(_ request: PermissionRequest, _ decision: PermissionDecision) {
        if case .allowForChat = decision { staysOn = true }
        process?.write(["type": "control_response",
                        "response": ["subtype": "success", "request_id": request.id, "response": request.reply(decision)] as [String: Any]])
    }

    /// Cancel the turn and keep the conversation, which ends with the process.
    override func interrupt() {
        guard isBusy, let stopping = process else { return }
        isBusy = false
        ignoreNextResult = true
        stopping.write(["type": "control_request", "request_id": "stop-\(UUID().uuidString)", "request": ["subtype": "interrupt"]])
        // A CLI too old to know the request would carry on working unseen.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.ignoreNextResult, self.process === stopping else { return }
            self.ignoreNextResult = false
            stopping.stop()
            self.found()
        }
    }

    override func parseLine(_ line: String) {
        guard let data = line.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }

        let type = json["type"] as? String ?? ""

        switch type {
        case "system":
            let subtype = json["subtype"] as? String ?? ""
            if subtype == "init" {
                resumeId = json["session_id"] as? String ?? resumeId
                process?.noteHelpers()
                onSessionReady?()
                // The init handshake lists every available slash command
                // (built-in + custom + skills) for this version/session.
                if let cmds = json["slash_commands"] as? [String], !cmds.isEmpty {
                    onProviderCommands?(cmds)
                }
            }

        case "stream_event":
            // Pieces of the reply as they are written. A subagent's words are
            // not the pet's, so those are left out.
            guard json["parent_tool_use_id"] as? String == nil,
                  let event = json["event"] as? [String: Any],
                  event["type"] as? String == "content_block_delta",
                  let delta = event["delta"] as? [String: Any],
                  delta["type"] as? String == "text_delta",
                  let text = delta["text"] as? String, !ignoreNextResult else { break }
            sawDelta = true
            onText?(text)

        case "control_request":
            guard let id = json["request_id"] as? String,
                  let request = json["request"] as? [String: Any],
                  request["subtype"] as? String == "can_use_tool" else { break }
            onPermission?(PermissionRequest(
                id: id, provider: .claude,
                tool: request["tool_name"] as? String ?? "Tool",
                input: request["input"] as? [String: Any] ?? [:],
                suggestions: request["permission_suggestions"] as? [[String: Any]] ?? []))

        case "rate_limit_event":
            if let info = json["rate_limit_info"] as? [String: Any] { PlanMeter.shared.note(info) }

        case "control_cancel_request":
            if let id = json["request_id"] as? String { onPermissionWithdrawn?(id) }

        case "assistant":
            let isSubagent = json["parent_tool_use_id"] as? String != nil
            if let message = json["message"] as? [String: Any],
               let content = message["content"] as? [[String: Any]] {
                for block in content {
                    let blockType = block["type"] as? String ?? ""
                    if blockType == "text", let text = block["text"] as? String {
                        if !sawDelta, !isSubagent { onText?(text) }
                    } else if blockType == "tool_use" {
                        let toolName = block["name"] as? String ?? "Tool"
                        let input = block["input"] as? [String: Any] ?? [:]
                        // It means to come back to these by itself.
                        if ["ScheduleWakeup", "CronCreate", "Monitor"].contains(toolName) || input["run_in_background"] as? Bool == true { staysOn = true }
                        let summary = formatToolSummary(toolName: toolName, input: input)
                        history.append(AgentMessage(role: .toolUse, text: "\(toolName): \(summary)"))
                        onToolUse?(toolName, input)
                    }
                }
            }

        case "user":
            if let message = json["message"] as? [String: Any],
               let content = message["content"] as? [[String: Any]] {
                for block in content {
                    if block["type"] as? String == "tool_result" {
                        let isError = block["is_error"] as? Bool ?? false
                        var summary = ""
                        if let resultInfo = json["tool_use_result"] as? [String: Any] {
                            if let text = resultInfo["type"] as? String, text == "text" {
                                if let file = resultInfo["file"] as? [String: Any],
                                   let path = file["filePath"] as? String {
                                    let lines = file["totalLines"] as? Int ?? 0
                                    summary = "\(path) (\(lines) lines)"
                                }
                            }
                        } else if let resultStr = json["tool_use_result"] as? String {
                            summary = String(resultStr.prefix(80))
                        }
                        if summary.isEmpty {
                            if let contentStr = block["content"] as? String {
                                summary = String(contentStr.prefix(80))
                            }
                        }
                        history.append(AgentMessage(role: .toolResult, text: isError ? "ERROR: \(summary)" : summary))
                        onToolResult?(summary, isError)
                    }
                }
            }

        case "result":
            sawDelta = false
            if ignoreNextResult {
                ignoreNextResult = false
                break
            }
            let result = json["result"] as? String ?? ""
            if json["is_error"] as? Bool == true {
                fail(!result.isEmpty ? result : (json["errors"] as? [String])?.first
                     ?? (json["subtype"] as? String ?? "error").replacingOccurrences(of: "_", with: " "))
            } else if !result.isEmpty {
                history.append(AgentMessage(role: .assistant, text: result))
            }
            let usage = json["usage"] as? [String: Any]
            if let spent = TurnUsage.reported(inputTokens: usage?["input_tokens"] as? Int,
                                          outputTokens: usage?["output_tokens"] as? Int,
                                          costUSD: added(to: json["total_cost_usd"] as? Double)) {
                onUsage?(spent)
            }
            // It may have begun this turn by itself, when something it had left
            // running was done. That counts as well.
            isBusy = true
            finish()

        default:
            break
        }
    }

    private func formatToolSummary(toolName: String, input: [String: Any]) -> String {
        switch toolName {
        case "Bash":
            return input["command"] as? String ?? ""
        case "Read":
            return input["file_path"] as? String ?? ""
        case "Edit", "Write":
            return input["file_path"] as? String ?? ""
        case "Glob":
            return input["pattern"] as? String ?? ""
        case "Grep":
            return input["pattern"] as? String ?? ""
        default:
            if let desc = input["description"] as? String { return desc }
            return input.keys.sorted().prefix(3).joined(separator: ", ")
        }
    }
}

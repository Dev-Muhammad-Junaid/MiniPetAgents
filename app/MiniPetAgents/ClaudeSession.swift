import Foundation

class ClaudeSession: AgentSession {
    private var process: Process?
    private var inputPipe: Pipe?
    private var outputPipe: Pipe?
    private var errorPipe: Pipe?
    private var lineBuffer = ""
    private(set) var isRunning = false
    private(set) var isBusy = false
    private static var binaryPath: String?

    var onText: ((String) -> Void)?
    var onError: ((String) -> Void)?
    var onToolUse: ((String, [String: Any]) -> Void)?
    var onToolResult: ((String, Bool) -> Void)?
    var onSessionReady: (() -> Void)?
    var onTurnComplete: (() -> Void)?
    var onProcessExit: (() -> Void)?
    var onUsage: ((TurnUsage) -> Void)?
    var onProviderCommands: (([String]) -> Void)?
    var onPermission: ((PermissionRequest) -> Void)?
    var onPermissionWithdrawn: ((String) -> Void)?
    /// Text already arrived in pieces, so the finished copy must be skipped.
    private var sawDelta = false
    /// A turn was cancelled and its closing `result` is still on the way.
    private var ignoreNextResult = false

    var history: [AgentMessage] = []   // satisfies { get set } protocol requirement
    var workingDirectory: URL?
    var model: String?
    var access: AgentAccess = .ask

    // MARK: - Process Lifecycle

    func start() {
        if let cached = Self.binaryPath {
            launchProcess(binaryPath: cached)
            return
        }

        let home = FileManager.default.homeDirectoryForCurrentUser.path
        ShellEnvironment.findBinary(name: "claude", fallbackPaths: [
            "\(home)/.local/bin/claude",
            "\(home)/.claude/local/bin/claude",
            "/usr/local/bin/claude",
            "/opt/homebrew/bin/claude"
        ]) { [weak self] path in
            guard let self = self else { return }
            guard let binaryPath = path else {
                let msg = "Claude CLI not found.\n\n\(AgentProvider.claude.installInstructions)"
                self.onError?(msg)
                self.history.append(AgentMessage(role: .error, text: msg))
                return
            }
            Self.binaryPath = binaryPath
            self.launchProcess(binaryPath: binaryPath)
        }
    }

    private func launchProcess(binaryPath: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binaryPath)
        var args = [
            "-p",
            "--output-format", "stream-json",
            "--input-format", "stream-json",
            "--verbose",
            "--include-partial-messages"
        ]
        // "stdio" sends permission questions down the same pipe as everything
        // else. It is how Anthropic's own Agent SDK does it.
        switch access {
        case .ask:   args += ["--permission-mode", "default", "--permission-prompt-tool", "stdio"]
        case .edits: args += ["--permission-mode", "acceptEdits", "--permission-prompt-tool", "stdio"]
        case .full:  args += ["--dangerously-skip-permissions"]
        }
        if let model = model { args += ["--model", model] }
        proc.arguments = args
        proc.currentDirectoryURL = workingDirectory ?? FileManager.default.homeDirectoryForCurrentUser
        proc.environment = ShellEnvironment.processEnvironment()

        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        proc.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                self?.isRunning = false
                self?.isBusy = false
                self?.onProcessExit?()
            }
        }

        let outText = TextStream(), errText = TextStream()
        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            if let text = outText.add(data) {
                DispatchQueue.main.async {
                    self?.processOutput(text)
                }
            }
        }

        errPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            if let text = errText.add(data) {
                DispatchQueue.main.async {
                    guard let text = meaningfulStderr(text) else { return }
                    if looksLikeAuthFailure(text) {
                        self?.onError?(AgentProvider.claude.notSignedInMessage)
                    } else {
                        self?.onError?(text)
                    }
                }
            }
        }

        do {
            try proc.run()
            process = proc
            inputPipe = inPipe
            outputPipe = outPipe
            errorPipe = errPipe
            isRunning = true
        } catch {
            let msg = "Failed to launch Claude CLI.\n\n\(AgentProvider.claude.installInstructions)\n\nError: \(error.localizedDescription)"
            onError?(msg)
            history.append(AgentMessage(role: .error, text: msg))
        }
    }

    func send(message: String) {
        send(message: message, attachments: [])
    }

    func send(message: String, attachments: [ChatAttachment]) {
        guard isRunning else { return }
        isBusy = true
        history.append(AgentMessage(role: .user, text: message))

        // Build content: plain string for text-only, content-block array when attachments present.
        let content: Any
        if attachments.isEmpty {
            content = message
        } else {
            var blocks: [[String: Any]] = []
            for att in attachments {
                switch att.kind {
                case .image(_, let png, let mediaType):
                    blocks.append([
                        "type": "image",
                        "source": ["type": "base64", "media_type": mediaType,
                                   "data": png.base64EncodedString()]
                    ])
                case .text(let fileContent):
                    blocks.append(["type": "text", "text": "[\(att.filename)]\n\(fileContent)"])
                }
            }
            blocks.append(["type": "text", "text": message])
            content = blocks
        }

        sawDelta = false
        if !write(["type": "user", "message": ["role": "user", "content": content] as [String: Any]]) {
            isBusy = false
            onError?("Claude is not running. Send again to start it.")
        }
    }

    /// One JSON object per line. False if the process is gone.
    @discardableResult
    private func write(_ object: [String: Any]) -> Bool {
        guard process?.isRunning == true, inputPipe != nil,
              var data = try? JSONSerialization.data(withJSONObject: object) else { return false }
        data.append(0x0A)
        return (try? inputPipe?.fileHandleForWriting.write(contentsOf: data)) != nil
    }

    func answer(_ request: PermissionRequest, _ decision: PermissionDecision) {
        var reply: [String: Any]
        switch decision {
        case .allow:
            reply = ["behavior": "allow", "updatedInput": request.input]
        case .allowForChat:
            reply = ["behavior": "allow", "updatedInput": request.input]
            // Keep the CLI's own suggestion, but only for this chat. Nothing is
            // written to the user's settings.
            let rules = request.suggestions.map { $0.merging(["destination": "session"]) { _, new in new } }
            if !rules.isEmpty { reply["updatedPermissions"] = rules }
        case .answer(let answers):
            reply = ["behavior": "allow",
                     "updatedInput": request.input.merging(["answers": answers]) { _, new in new }]
        case .deny:
            reply = ["behavior": "deny", "message": "The user said no."]
        }
        write(["type": "control_response",
               "response": ["subtype": "success", "request_id": request.id, "response": reply] as [String: Any]])
    }

    /// Cancel the turn and keep the conversation. This used to restart the
    /// process, which made the pet forget everything said so far.
    func interrupt() {
        guard isBusy else { return }
        isBusy = false
        ignoreNextResult = true
        let sent = write(["type": "control_request", "request_id": "stop-\(UUID().uuidString)",
                          "request": ["subtype": "interrupt"]])
        guard sent else { return relaunch() }
        // A CLI too old to know the request would carry on working unseen.
        let stopping = process
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.ignoreNextResult, self.process === stopping else { return }
            self.relaunch()
        }
    }

    private func relaunch() {
        ignoreNextResult = false
        terminate()
        lineBuffer = ""
        if let path = Self.binaryPath { launchProcess(binaryPath: path) }
    }

    func terminate() {
        process?.terminationHandler = nil
        outputPipe?.fileHandleForReading.readabilityHandler = nil
        errorPipe?.fileHandleForReading.readabilityHandler = nil
        process?.terminate()
        process = nil
        inputPipe = nil
        isRunning = false
        isBusy = false
    }

    // MARK: - NDJSON Parsing

    private func processOutput(_ text: String) {
        lineBuffer += text
        while let newlineRange = lineBuffer.range(of: "\n") {
            let line = String(lineBuffer[lineBuffer.startIndex..<newlineRange.lowerBound])
            lineBuffer = String(lineBuffer[newlineRange.upperBound...])
            if !line.isEmpty {
                parseLine(line)
            }
        }
    }

    func parseLine(_ line: String) {
        guard let data = line.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }

        let type = json["type"] as? String ?? ""

        switch type {
        case "system":
            let subtype = json["subtype"] as? String ?? ""
            if subtype == "init" {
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
            isBusy = false
            let failed = json["is_error"] as? Bool ?? false
            if let result = json["result"] as? String, !result.isEmpty {
                // Only trust the wording when the CLI says it failed. A reply
                // that merely mentions signing in is not a sign-in problem.
                if failed, looksLikeAuthFailure(result) {
                    let msg = AgentProvider.claude.notSignedInMessage
                    history.append(AgentMessage(role: .error, text: msg))
                    onError?(msg)
                } else if failed {
                    history.append(AgentMessage(role: .error, text: result))
                    onError?(result)
                } else {
                    history.append(AgentMessage(role: .assistant, text: result))
                }
            } else if failed {
                let why = (json["errors"] as? [String])?.first
                    ?? (json["subtype"] as? String ?? "error").replacingOccurrences(of: "_", with: " ")
                history.append(AgentMessage(role: .error, text: why))
                onError?(why)
            }
            let usage = json["usage"] as? [String: Any]
            if let spent = TurnUsage.reported(inputTokens: usage?["input_tokens"] as? Int,
                                          outputTokens: usage?["output_tokens"] as? Int,
                                          costUSD: json["total_cost_usd"] as? Double) {
                onUsage?(spent)
            }
            onTurnComplete?()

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

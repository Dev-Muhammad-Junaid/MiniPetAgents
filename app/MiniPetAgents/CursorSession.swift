import Foundation

class CursorSession: AgentSession {
    private var process: Process?
    private var outputPipe: Pipe?
    private var errorPipe: Pipe?
    private var lineBuffer = ""
    /// Whether anything has been said since the last message was sent.
    private var hasSpoken = false
    private(set) var isRunning = false
    private(set) var isBusy = false
    /// Chat id captured from the first turn's `session_id`; used with
    /// `--resume` so follow-up messages keep conversation context.
    private var chatId: String?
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

    var history: [AgentMessage] = []
    var workingDirectory: URL?
    var model: String?
    var access: AgentAccess = .ask

    // MARK: - Lifecycle

    func start() {
        if Self.binaryPath != nil {
            isRunning = true
            onSessionReady?()
            return
        }

        let home = FileManager.default.homeDirectoryForCurrentUser.path
        // Cursor CLI installs as `cursor-agent` (and `agent` on newer builds)
        // at ~/.local/bin, via: curl https://cursor.com/install -fsS | bash
        ShellEnvironment.findBinary(name: "cursor-agent", fallbackPaths: [
            "\(home)/.local/bin/cursor-agent",
            "\(home)/.local/bin/agent"
        ]) { [weak self] path in
            guard let self = self else { return }

            if let binaryPath = path {
                Self.binaryPath = binaryPath
                self.isRunning = true
                self.onSessionReady?()
                return
            }

            ShellEnvironment.findBinary(name: "agent", fallbackPaths: [
                "\(home)/.local/bin/agent"
            ]) { [weak self] fallbackPath in
                guard let self = self else { return }
                guard let binaryPath = fallbackPath else {
                    let msg = "Cursor Agent not found.\n\n\(AgentProvider.cursor.installInstructions)"
                    self.onError?(msg)
                    self.history.append(AgentMessage(role: .error, text: msg))
                    return
                }
                Self.binaryPath = binaryPath
                self.isRunning = true
                self.onSessionReady?()
            }
        }
    }

    func send(message: String) {
        guard isRunning, let binaryPath = Self.binaryPath else { return }
        guard !isBusy else {
            onError?("Cursor is still working on the previous message — please wait.")
            return
        }
        isBusy = true
        history.append(AgentMessage(role: .user, text: message))
        hasSpoken = false
        lineBuffer = ""

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binaryPath)
        // Non-interactive print mode with structured NDJSON output.
        // `--resume <chatId>` keeps context across turns; `--force` allows
        // file edits without an interactive approval prompt.
        var args = ["-p", "--output-format", "stream-json"]
        switch access {
        case .ask:   args += ["--mode", "ask"]
        case .edits: args += ["--force", "--sandbox", "enabled"]
        case .full:  args += ["--force"]
        }
        if let chatId = chatId {
            args += ["--resume", chatId]
        }
        if let model = model { args += ["--model", model] }
        args.append(message)
        proc.arguments = args
        proc.currentDirectoryURL = workingDirectory ?? FileManager.default.homeDirectoryForCurrentUser
        proc.environment = ShellEnvironment.processEnvironment()

        let outPipe = Pipe()
        let errPipe = Pipe()
        // Never let the CLI inherit the app's stdin. An inherited terminal
        // makes Node-based CLIs think they're interactive and try to render a
        // TUI, which blows up with "Raw mode is not supported on the current
        // process.stdin". We only ever want headless output here.
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        proc.terminationHandler = { [weak self] p in
            // Its last words can still be on their way when it exits.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                guard let self = self else { return }
                // The next message may already have started another one.
                guard self.process == nil || self.process === p else { return }
                self.process = nil
                // Flush any remaining buffered output.
                let tail = self.lineBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
                if !tail.isEmpty {
                    self.parseLine(tail)
                    self.lineBuffer = ""
                }
                if self.isBusy {
                    self.isBusy = false
                    self.onTurnComplete?()
                }
                self.onProcessExit?()
            }
        }

        let outText = TextStream(), errText = TextStream()
        outPipe.fileHandleForReading.readabilityHandler = { [weak self, weak proc] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = outText.add(data) else { return }
            DispatchQueue.main.async {
                // Late words from the last message are not part of this one.
                guard let current = self?.process, current === proc else { return }
                guard let self = self else { return }
                self.lineBuffer += text
                while let nl = self.lineBuffer.range(of: "\n") {
                    let line = String(self.lineBuffer[self.lineBuffer.startIndex..<nl.lowerBound])
                    self.lineBuffer = String(self.lineBuffer[nl.upperBound...])
                    self.parseLine(line)
                }
            }
        }

        errPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = errText.add(data) else { return }
            DispatchQueue.main.async {
                guard let text = meaningfulStderr(text) else { return }
                if looksLikeAuthFailure(text) {
                    self?.onError?(AgentProvider.cursor.notSignedInMessage)
                } else {
                    self?.onError?(text)
                }
            }
        }

        do {
            try proc.run()
            process = proc
            outputPipe = outPipe
            errorPipe = errPipe
        } catch {
            isBusy = false
            let msg = "Failed to launch Cursor Agent: \(error.localizedDescription)"
            onError?(msg)
            history.append(AgentMessage(role: .error, text: msg))
        }
    }

    func interrupt() {
        guard isBusy, let proc = process else { return }
        // Detach handlers so the kill doesn't fire onTurnComplete; the captured
        // chatId is kept so the next message resumes this conversation.
        proc.terminationHandler = nil
        outputPipe?.fileHandleForReading.readabilityHandler = nil
        errorPipe?.fileHandleForReading.readabilityHandler = nil
        proc.terminate()
        process = nil
        lineBuffer = ""
        isBusy = false
    }

    func terminate() {
        outputPipe?.fileHandleForReading.readabilityHandler = nil
        errorPipe?.fileHandleForReading.readabilityHandler = nil
        process?.terminate()
        process = nil
        isRunning = false
        isBusy = false
        chatId = nil
    }

    /// Cursor exposes a headless model list; parse what it prints.
    func listModels(completion: @escaping ([String]) -> Void) {
        guard let path = Self.binaryPath else { completion([]); return }
        captureModelList(binaryPath: path,
                         arguments: ["--list-models"],
                         environment: ShellEnvironment.processEnvironment(),
                         completion: completion)
    }

    // MARK: - Output parsing (cursor-agent stream-json)

    func parseLine(_ line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        guard let data = trimmed.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            // Plain-text line — stream directly.
            history.append(AgentMessage(role: .assistant, text: trimmed))
            onText?(trimmed)
            return
        }

        // Every event carries the chat id; capture it for --resume.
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
            isBusy = false
            // The result repeats everything already said this turn, joined up.
            if let text = json["result"] as? String, !text.isEmpty, !hasSpoken {
                if json["is_error"] as? Bool == true { onError?(text) } else { onText?(text) }
                history.append(AgentMessage(role: json["is_error"] as? Bool == true ? .error : .assistant, text: text))
            }
            if let usage = json["usage"] as? [String: Any],
               let spent = TurnUsage.reported(
                    inputTokens: usage["input_tokens"] as? Int ?? usage["inputTokens"] as? Int,
                    outputTokens: usage["output_tokens"] as? Int ?? usage["outputTokens"] as? Int,
                    costUSD: json["total_cost_usd"] as? Double) {
                onUsage?(spent)
            }
            onTurnComplete?()

        case "error":
            let msg = json["message"] as? String ?? json["error"] as? String ?? trimmed
            onError?(msg)
            history.append(AgentMessage(role: .error, text: msg))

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

import Foundation

class CopilotSession: AgentSession {
    private var process: Process?
    private var outputPipe: Pipe?
    private var errorPipe: Pipe?
    private var lineBuffer = ""
    private let conversationId = UUID().uuidString.lowercased()
    private(set) var isRunning = false
    /// Set directly only by tests.
    var isBusy = false
    private var useJsonOutput = true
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
        ShellEnvironment.findBinary(name: "copilot", fallbackPaths: [
            "\(home)/.local/bin/copilot",
            "\(home)/.npm-global/bin/copilot",
            "/usr/local/bin/copilot",
            "/opt/homebrew/bin/copilot"
        ]) { [weak self] path in
            guard let self = self else { return }
            if let binaryPath = path {
                Self.binaryPath = binaryPath
                self.isRunning = true
                self.onSessionReady?()
            } else {
                let msg = "Copilot CLI not found.\n\n\(AgentProvider.copilot.installInstructions)"
                self.onError?(msg)
                self.history.append(AgentMessage(role: .error, text: msg))
            }
        }
    }

    func send(message: String) {
        guard isRunning, let binaryPath = Self.binaryPath else { return }
        isBusy = true
        history.append(AgentMessage(role: .user, text: message))
        lineBuffer = ""

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binaryPath)

        // Naming the conversation keeps it this pet's own. "--continue" picks
        // up whichever ran last, which may be another pet's, or the user's.
        var args = ["-p", message, "--resume=\(conversationId)"]
        if useJsonOutput {
            args.append(contentsOf: ["--output-format", "json"])
        } else {
            args.append("-s")
        }
        // With nobody at a terminal, Copilot refuses any tool it was not given.
        switch access {
        case .ask:   break
        case .edits: args.append("--allow-tool=write")
        case .full:  args.append("--allow-all")
        }
        if let model = model { args += ["--model", model] }
        proc.arguments = args

        proc.currentDirectoryURL = workingDirectory ?? FileManager.default.homeDirectoryForCurrentUser
        proc.environment = ShellEnvironment.processEnvironment(extraPaths: [
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".npm-global/bin").path
        ])

        let outPipe = Pipe()
        let errPipe = Pipe()
        // Never let the CLI inherit the app's stdin. An inherited terminal
        // makes Node-based CLIs think they're interactive and try to render a
        // TUI, which blows up with "Raw mode is not supported on the current
        // process.stdin". We only ever want headless output here.
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        var collectedPlainText = ""

        proc.terminationHandler = { [weak self] p in
            // Its last words can still be on their way when it exits.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                guard let self = self else { return }
                // The next message may already have started another one.
                guard self.process == nil || self.process === p else { return }
                self.process = nil

                if self.useJsonOutput {
                    if !self.lineBuffer.isEmpty {
                        self.parseLine(self.lineBuffer)
                        self.lineBuffer = ""
                    }
                } else {
                    let text = collectedPlainText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty {
                        self.history.append(AgentMessage(role: .assistant, text: text))
                        self.onText?(text)
                    }
                }

                if self.isBusy {
                    self.isBusy = false
                    self.onTurnComplete?()
                }
            }
        }

        let outText = TextStream(), errText = TextStream()
        outPipe.fileHandleForReading.readabilityHandler = { [weak self, weak proc] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            if let text = outText.add(data) {
                DispatchQueue.main.async {
                    // Late words from the last message are not part of this one.
                    guard let current = self?.process, current === proc else { return }
                    if self?.useJsonOutput == true {
                        self?.processOutput(text)
                    } else {
                        collectedPlainText += text
                    }
                }
            }
        }

        errPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            if let text = errText.add(data) {
                DispatchQueue.main.async {
                    // A sign-in problem is not a crash — swap the raw stderr
                    // dump for something the user can act on.
                    guard let text = meaningfulStderr(text) else { return }
                    if looksLikeAuthFailure(text) {
                        self?.onError?(AgentProvider.copilot.notSignedInMessage)
                    } else {
                        self?.onError?(text)
                    }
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
            let msg = "Failed to launch Copilot CLI: \(error.localizedDescription)"
            onError?(msg)
            history.append(AgentMessage(role: .error, text: msg))
        }
    }

    func interrupt() {
        guard isBusy, let proc = process else { return }
        // Detach handlers so the kill doesn't fire onTurnComplete; conversation
        // continuity state is left intact so the next message keeps context.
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
    }

    // MARK: - JSONL Parsing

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

    private func finish() {
        guard isBusy else { return }
        isBusy = false
        onTurnComplete?()
    }

    func parseLine(_ line: String) {
        guard let rawData = line.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: rawData) as? [String: Any] else {
            if history.count <= 1 {
                useJsonOutput = false
                let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    history.append(AgentMessage(role: .assistant, text: text))
                    onText?(text)
                }
            }
            return
        }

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
            let msg = data["message"] as? String ?? data["error"] as? String ?? "Unknown error"
            onError?(msg)
            history.append(AgentMessage(role: .error, text: msg))

        default:
            break
        }
    }
}

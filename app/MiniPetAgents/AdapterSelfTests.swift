import Foundation

/// What each CLI prints, fed to its adapter line by line. The lines follow each
/// tool's published format, so these run without the tool or an account.
enum AdapterSelfTest {
    static func run(expect: (Bool, String) -> Void, section: (String) -> Void) {
        section("reading what the agents print")

        let words = "Fixé ✓ 🎉 done", bytes = Array(words.utf8)
        for size in 1...4 {
            let stream = TextStream()
            let read = stride(from: 0, to: bytes.count, by: size)
                .compactMap { stream.add(Data(bytes[$0..<min($0 + size, bytes.count)])) }.joined()
            expect(read == words, "keeps every character when output arrives \(size) byte\(size == 1 ? "" : "s") at a time")
        }

        let copilot = CopilotSession()
        var ends = 0, tools: [String] = [], errors: [String] = [], failures = 0
        copilot.onTurnComplete = { ends += 1 }
        copilot.onToolUse = { name, _ in tools.append(name) }
        copilot.onError = { errors.append($0) }
        copilot.isBusy = true
        feed(copilot.parseLine, [
            ["type": "assistant.turn_start", "data": [:]],
            ["type": "tool.execution_start", "data": ["toolName": "bash", "arguments": ["command": "ls"]]],
            ["type": "tool.execution_complete", "data": ["success": true, "result": ["content": "a b"]]],
            ["type": "assistant.turn_end", "data": [:]],
        ])
        expect(ends == 0 && copilot.isBusy, "Copilot is still working after its first step")
        expect(tools == ["Bash"], "Copilot's tools are seen")
        feed(copilot.parseLine, [
            ["type": "assistant.message", "data": ["content": "Two files."]],
            ["type": "assistant.turn_end", "data": [:]],
            ["type": "session.idle", "data": [:]],
            ["type": "result", "data": [:]],
        ])
        expect(ends == 1 && !copilot.isBusy, "Copilot finishes once, at the end")
        feed(copilot.parseLine, [["type": "session.error", "data": ["message": "No quota"]]])
        expect(errors == ["No quota"], "Copilot's errors are shown")

        let codex = CodexSession()
        var paths: [String] = []
        tools = []
        codex.onToolUse = { name, input in tools.append(name); if let p = input["file_path"] as? String { paths.append(p) } }
        codex.onToolResult = { _, isError in if isError { failures += 1 } }
        feed(codex.parseLine, [
            ["type": "item.completed", "item": ["type": "file_change", "status": "completed",
                                                "changes": [["path": "a.swift", "kind": "add"], ["path": "b.swift", "kind": "update"]]]],
            ["type": "item.started", "item": ["type": "web_search", "query": "swift"]],
        ])
        expect(paths == ["a.swift", "b.swift"] && tools == ["Write", "Edit", "WebSearch"], "Codex names every file it changed")
        feed(codex.parseLine, [["type": "item.completed", "item": ["type": "command_execution", "command": "rm x", "status": "declined"]]])
        expect(failures == 1, "a command Codex was refused is not shown as done")

        let cursor = CursorSession()
        func says(_ text: String) -> [String: Any] {
            ["type": "assistant", "message": ["content": [["type": "text", "text": text]]]]
        }
        feed(cursor.parseLine, [says("Looking."), says("Fixed."), ["type": "result", "result": "Looking.Fixed."]])
        expect(cursor.history.map(\.text) == ["Looking.", "Fixed."], "Cursor does not repeat its answer")

        let shell = ShellEnvironment.parse("Welcome back!\n\0[[env\0PATH=/a:/b\0NOTE=one\ntwo=2\0env]]\0")
        expect(shell == ["PATH": "/a:/b", "NOTE": "one\ntwo=2"], "reads a shell environment with new lines in it")
        expect(ShellEnvironment.parse("no markers") == nil, "and gives up on one it cannot read")

        section("one message at a time")
        quickMessages(expect)
    }

    /// Finding and starting an agent takes a moment. Until then it is not busy
    /// yet, though a message is already on its way to it.
    private static func quickMessages(_ expect: (Bool, String) -> Void) {
        ActivityStore.shared.isolated {
            let agent = SlowAgent(), pet = PetConversation(slug: "self-test", session: agent)
            var refused = 0, failed = 0
            pet.observe(agent) { event in
                switch event {
                case .refused: refused += 1
                case .failed: failed += 1
                default: break
                }
            }
            func wait(_ seconds: TimeInterval) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }

            pet.send("one")
            pet.send("two")
            expect(refused == 1, "refuses a second message while the agent is still starting")
            agent.isRunning = true
            wait(0.4)
            expect(agent.heard == ["one"] && failed == 0, "and the first still arrives, unharmed")
            pet.send("three")
            expect(refused == 2 && agent.heard == ["one"], "refuses another while the agent works")
            agent.isBusy = false
            agent.onTurnComplete?()
            wait(0.1)
            pet.send("four")
            wait(0.2)
            expect(agent.heard == ["one", "four"] && refused == 2, "and takes the next once it is done")
            pet.reset()
        }
    }

    private static func feed(_ parse: (String) -> Void, _ events: [[String: Any]]) {
        for event in events {
            if let data = try? JSONSerialization.data(withJSONObject: event) { parse(String(decoding: data, as: UTF8.self)) }
        }
    }
}

/// Answers like the real ones do, but takes its time to start.
private final class SlowAgent: AgentSession {
    var isRunning = false, isBusy = false
    var heard: [String] = []
    var history: [AgentMessage] = []
    var workingDirectory: URL?, model: String?, access = AgentAccess.ask
    var onText: ((String) -> Void)?, onError: ((String) -> Void)?
    var onToolUse: ((String, [String: Any]) -> Void)?, onToolResult: ((String, Bool) -> Void)?
    var onSessionReady: (() -> Void)?, onTurnComplete: (() -> Void)?, onProcessExit: (() -> Void)?
    var onUsage: ((TurnUsage) -> Void)?, onProviderCommands: (([String]) -> Void)?

    func start() {}
    func send(message: String) {
        guard !isBusy else { onError?("Still working"); return }
        isBusy = true
        heard.append(message)
    }
    func interrupt() { isBusy = false }
    func terminate() { isRunning = false; isBusy = false }
}

import Foundation

/// What each CLI prints, fed to its adapter line by line. The lines follow each
/// tool's published format, so these run without the tool or an account.
enum AdapterSelfTest {
    static func run(expect: (Bool, String) -> Void, section: (String) -> Void) {
        section("reading what the agents print")

        let words = ["Fixé ✓ 🎉 done", "second", "no end"], bytes = Array(words.joined(separator: "\n").utf8)
        for size in [1, 2, 3, 4, 100] {
            let cutter = LineCutter()
            let read = stride(from: 0, to: bytes.count, by: size)
                .flatMap { cutter.add(Data(bytes[$0..<min($0 + size, bytes.count)])) } + [cutter.finish()].compactMap { $0 }
            expect(read == words, "keeps every line and character when output arrives \(size) byte\(size == 1 ? "" : "s") at a time")
        }
        running(expect)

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
        feed(copilot.parseLine, [["type": "session.error", "data": ["message": "CAPIError: 400 The requested model is not supported."]]])
        expect(errors.last?.hasPrefix("Copilot can't use the model it chose. Choose another one") == true, "and one about its model says what to do")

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
        section("going on with a chat")
        memory(expect)
    }

    private static func wait(_ seconds: TimeInterval, until done: () -> Bool = { false }) {
        let end = Date(timeIntervalSinceNow: seconds)
        while !done(), Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
    }

    private static func memory(_ expect: (Bool, String) -> Void) {
        let old = #"[{"role":"user","text":"hi"}]"#, new = SavedChat(messages: [AgentMessage(role: .user, text: "hi")], agentId: "a", folder: "/b", spent: 0.5)
        expect(SavedChat.read(Data(old.utf8))?.messages.first?.text == "hi", "chats from before are still read")
        let back = (try? JSONEncoder().encode(new)).flatMap(SavedChat.read)
        expect(back?.agentId == "a" && back?.folder == "/b" && back?.spent == 0.5 && back?.messages.count == 1, "a chat is saved with the agent's own name for it")

        // Knows nothing of its old chat, and says so the way Claude does.
        final class Forgetful: OneShotSession {
            var heard: [String] = []
            override func arguments(for message: String) -> [String] {
                heard.append(message)
                return ["-c", resumeId == nil ? "echo hello" : "echo 'No conversation found with session ID: 1' >&2; exit 1"]
            }
            override func parseLine(_ line: String) { history.append(AgentMessage(role: .assistant, text: line)) }
        }
        let agent = Forgetful(.claude)
        var errors: [String] = [], ends = 0
        agent.onError = { errors.append($0) }
        agent.onTurnComplete = { ends += 1 }
        (agent.path, agent.isRunning, agent.workingDirectory) = ("/bin/sh", true, FileManager.default.temporaryDirectory)
        agent.history = [AgentMessage(role: .user, text: "first"), AgentMessage(role: .toolUse, text: "Bash: ls"), AgentMessage(role: .assistant, text: "answer")]
        agent.resumeId = "1"
        agent.send(message: "next")
        wait(3) { ends > 0 }
        expect(agent.heard.first == "next", "an agent that knows the chat is only sent the new message")
        let told = agent.heard.last ?? ""
        expect(agent.heard.count == 2 && errors.isEmpty && ends == 1, "one that has lost it is asked again, without a word about it")
        expect(told.contains("Me: first") && told.contains("You: answer") && told.hasSuffix("next") && !told.contains("Bash"), "and told what was said before")
        expect(agent.history.map(\.text) == ["first", "Bash: ls", "answer", "next", "hello"], "which the transcript leaves out")
        for text in ["no rollout found for thread id 1", "Session not found: 1", "Chat 1 does not exist"] { expect(AgentSession.meansForgotten(text), "understands \"\(text)\"") }
        expect(!["Model not found", "No space left on device", "You are out of credits for this session"].contains(where: AgentSession.meansForgotten), "and other problems are not mistaken for it")

        let claude = ClaudeSession()
        var costs: [Double?] = []
        claude.onUsage = { costs.append($0.costUSD.map { ($0 * 100).rounded() / 100 }) }
        func result(_ total: Double) -> [String: Any] { ["type": "result", "result": "ok", "usage": ["input_tokens": 1, "output_tokens": 1], "total_cost_usd": total] }
        feed(claude.parseLine, [result(0.10), result(0.25)])
        (claude.resumeId, claude.spent) = ("1", nil)
        feed(claude.parseLine, [result(0.40), result(0.45)])
        expect(costs == [0.10, 0.15, nil, 0.05], "Claude's running total is not booked again with every message")

        let server = AgentProcess("/bin/sh", ["-c", "sleep 9 & echo a; read x; sleep 9 & echo b; read x"], in: FileManager.default.temporaryDirectory, environment: [:], takesInput: true)
        var lines: [String] = []
        server.onLine = { lines.append($0) }
        try? server.start()
        wait(3) { lines.count == 1 }
        server.noteHelpers()
        let before = server.leftSomethingRunning
        server.write([:])
        wait(3) { lines.count == 2 }
        expect(!before && server.leftSomethingRunning, "a server the agent was asked for is told from its own helpers")
        server.stop()

        ActivityStore.shared.isolated {
            let idle = SlowAgent(.claude), pet = PetConversation(slug: "self-test", session: idle), patience = PetConversation.patience
            PetConversation.patience = 0.2
            defer { PetConversation.patience = patience }
            idle.isRunning = true
            pet.send("one")
            wait(0.4)
            expect(pet.session != nil, "an agent stays while it works")
            idle.isBusy = false
            idle.onTurnComplete?()
            wait(0.4)
            expect(pet.session == nil && !idle.isRunning && pet.status == .done, "and leaves after a while, to free its memory")
            pet.reset()
        }
    }

    /// A real program stands in for the agent.
    private static func running(_ expect: (Bool, String) -> Void) {
        func shell(_ script: String, takesInput: Bool = false) -> AgentProcess {
            AgentProcess("/bin/sh", ["-c", script], in: FileManager.default.temporaryDirectory, environment: [:], takesInput: takesInput)
        }
        func work() -> Double {
            var r = rusage()
            getrusage(RUSAGE_SELF, &r)
            return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1_000_000
        }
        var lines: [String] = [], log: [String] = [], ends: [Int32] = []
        let short = shell("echo one; echo hm >&2; printf two; exit 3")
        short.onLine = { lines.append($0) }
        short.onLog = { log.append($0) }
        short.onEnd = { ends.append($0) }
        try? short.start()
        // The first program can take seconds to start on a busy Mac.
        wait(15) { !ends.isEmpty }
        expect(lines == ["one", "two"] && log == ["hm"] && ends == [3], "hears an agent out before saying it has ended")
        let before = work()
        wait(0.5)
        expect(work() - before < 0.1, "an agent that has finished takes no more work (\(Int((work() - before) * 200)) % of a core)")

        ends = []
        let parent = shell("sleep 3 & echo started")
        parent.onEnd = { ends.append($0) }
        let began = Date()
        try? parent.start()
        wait(2.5) { !ends.isEmpty }
        expect(ends == [0] && Date().timeIntervalSince(began) < 2, "ends with the agent, not with something it left running")

        lines = []
        let slow = shell("sleep 1.5; wc -c", takesInput: true)
        slow.onLine = { lines.append($0.trimmingCharacters(in: .whitespaces)) }
        try? slow.start()
        let sent = Date()
        slow.write(["long": String(repeating: "x", count: 3_000_000)])
        expect(Date().timeIntervalSince(sent) < 1, "a long message does not keep the app waiting")
        slow.closeInput()
        wait(5) { !lines.isEmpty }
        expect(lines == ["3000012"], "and arrives whole")

        ends = []
        let stopped = shell("echo a; sleep 5; echo b")
        stopped.onEnd = { ends.append($0) }
        try? stopped.start()
        wait(0.1)
        stopped.stop()
        wait(0.3)
        expect(ends.isEmpty, "nothing more is heard from an agent that was stopped")
    }

    /// Finding and starting an agent takes a moment. Until then it is not busy
    /// yet, though a message is already on its way to it.
    private static func quickMessages(_ expect: (Bool, String) -> Void) {
        ActivityStore.shared.isolated {
            let agent = SlowAgent(.claude), pet = PetConversation(slug: "self-test", session: agent)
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
    var heard: [String] = []
    override var mayLeave: Bool { !isBusy }

    override func start() {}
    override func send(message: String, attachments: [ChatAttachment] = []) {
        guard !isBusy else { onError?("Still working"); return }
        isBusy = true
        heard.append(message)
    }
}

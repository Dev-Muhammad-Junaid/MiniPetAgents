import AppKit

/// Agents that share one protocol. Here the agent isn't there: its lines are fed
/// in, and what the app says back is looked at. `runLive` uses the real ones.
enum ACPSelfTest {
    typealias Fields = [String: Any]

    /// One conversation, and all that the pet hears of it.
    private final class Stage {
        let agent = ACPSession(.opencode)
        var sent: [Fields] = [], asked: [PermissionRequest] = [], withdrawn: [String] = []
        var said = "", tools: [String] = [], errors: [String] = [], ends = 0, usage: TurnUsage?

        init(_ access: AgentAccess = .ask, in folder: URL, opens: Bool = true) {
            agent.access = access
            agent.workingDirectory = folder
            agent.say = { [unowned self] in self.sent.append($0) }
            agent.onText = { [unowned self] in self.said += $0 }
            agent.onToolUse = { [unowned self] in self.tools.append("\($0) \(PetConversation.summary(of: $1))") }
            agent.onPermission = { [unowned self] in self.asked.append($0) }
            agent.onPermissionWithdrawn = { [unowned self] in self.withdrawn.append($0) }
            agent.onError = { [unowned self] in self.errors.append($0) }
            agent.onTurnComplete = { [unowned self] in self.ends += 1 }
            agent.onUsage = { [unowned self] in self.usage = $0 }
            agent.isRunning = true
            agent.greet()
            if opens { open() }
        }

        func open() {
            reply(["agentCapabilities": ["promptCapabilities": ["image": true]]])
            reply(["sessionId": "s1", "modes": ["currentModeId": "auto", "availableModes": [["id": "auto"], ["id": "default"]]]])
            reply([:])
        }

        var methods: [String] { sent.compactMap { $0["method"] as? String } }

        /// The answer to the last thing the app asked for.
        func reply(_ result: Fields, error: Fields? = nil) {
            guard let id = sent.last(where: { $0["method"] != nil && $0["id"] != nil })?["id"] else { return }
            hear(error.map { ["id": id, "error": $0] } ?? ["id": id, "result": result])
        }

        func hear(_ message: Fields) {
            agent.parseLine(String(decoding: (try? JSONSerialization.data(withJSONObject: message)) ?? Data(), as: UTF8.self))
        }

        func update(_ kind: String, _ fields: Fields) {
            hear(["method": "session/update", "params": ["sessionId": "s1", "update": fields.merging(["sessionUpdate": kind]) { $1 }]])
        }

        func says(_ text: String, _ id: String = "m1") { update("agent_message_chunk", ["messageId": id, "content": ["type": "text", "text": text]]) }

        func wants(_ id: Any, _ call: Fields) {
            let options = [("always", "allow_always"), ("once", "allow_once"), ("no", "reject_once")].map { ["optionId": $0.0, "kind": $0.1, "name": $0.0] }
            hear(["id": id, "method": "session/request_permission",
                  "params": ["sessionId": "s1", "toolCall": call.merging(["toolCallId": "call-\(id)", "status": "pending"]) { $1 }, "options": options]])
        }

        func run(_ command: String) -> Fields { ["kind": "execute", "title": command, "rawInput": ["command": command]] }
        func edit(_ path: String) -> Fields { ["kind": "edit", "title": "File", "locations": [["path": path]]] }

        /// What the app chose for the last question it answered.
        var choice: String? {
            let outcome = (sent.last { $0["method"] == nil }?["result"] as? Fields)?["outcome"] as? Fields
            return outcome?["optionId"] as? String ?? outcome?["outcome"] as? String
        }
    }

    static func run(expect: (Bool, String) -> Void, section: (String) -> Void) {
        section("agents that share one protocol")
        let files = FileManager.default, folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("mpa-acp-\(getpid())")
        try? files.createDirectory(at: folder.appendingPathComponent("src"), withIntermediateDirectories: true)
        try? files.createSymbolicLink(atPath: folder.appendingPathComponent("away").path, withDestinationPath: "/Library")
        try? files.createSymbolicLink(atPath: folder.appendingPathComponent("nowhere.txt").path, withDestinationPath: "/Library/none.txt")
        defer { try? files.removeItem(at: folder) }

        let early = Stage(in: folder, opens: false)
        early.agent.send(message: "hello")
        expect(early.methods == ["initialize"] && early.agent.isBusy, "a message sent while the agent is starting waits")
        early.open()
        expect(early.methods == ["initialize", "session/new", "session/set_mode", "session/prompt"], "it is told to ask first, and then gets the message")
        expect((early.sent[1]["params"] as? Fields)?["cwd"] as? String == folder.path, "it works in the pet's folder")

        let home = ACPSession(.opencode), away = ACPSession(.opencode)
        away.workingDirectory = folder
        expect(home.rules["OPENCODE_CONFIG_CONTENT"] != nil && away.rules["OPENCODE_CONFIG_CONTENT"] == nil, "OpenCode never copies your whole home folder")

        let s = Stage(in: folder)
        s.agent.send(message: "go", attachments: [ChatAttachment(filename: "a.png", kind: .image(NSImage(), Data([1])))])
        let blocks = (s.sent.last?["params"] as? Fields)?["prompt"] as? [Fields]
        expect(blocks?.compactMap { $0["type"] as? String } == ["image", "text"], "pictures go along with the message")
        s.says("Let me "); s.says("look."); s.says("One moment.", "m2")
        s.update("tool_call", ["toolCallId": "t", "title": "bash", "kind": "execute", "status": "pending", "rawInput": Fields()])
        expect(s.tools.isEmpty, "a tool is not shown before it is known what it does")
        for status in ["in_progress", "in_progress", "completed", "completed"] {
            s.update("tool_call_update", ["toolCallId": "t", "status": status, "title": "ls", "rawInput": ["command": "ls"], "content": [["type": "content", "content": ["type": "text", "text": "a b"]]]])
        }
        expect(s.tools == ["Bash ls"], "and then only once")
        s.says("Two files.", "m3")
        s.update("usage_update", ["cost": ["amount": 0.25, "currency": "USD"]])
        s.reply(["stopReason": "end_turn", "usage": ["inputTokens": 10, "outputTokens": 5]])
        expect(s.agent.history.map(\.text) == ["go", "Let me look.\n\nOne moment.", "Bash: ls", "a b", "Two files."], "the transcript keeps the order of words and tools")
        expect(s.ends == 1 && !s.agent.isBusy && s.usage == TurnUsage(inputTokens: 10, outputTokens: 5, costUSD: 0.25), "a turn ends once, with what it used")
        s.agent.send(message: "again")
        s.update("usage_update", ["cost": ["amount": 0.75]])
        s.reply(["stopReason": "end_turn"])
        expect(s.usage?.costUSD == 0.5, "the agent's running total is not counted twice")

        section("going on with a chat in it")
        let later = Stage(in: folder, opens: false)
        later.agent.history = [AgentMessage(role: .user, text: "first"), AgentMessage(role: .assistant, text: "answer")]
        later.agent.resumeId = "old"
        later.agent.send(message: "next")
        later.reply(["agentCapabilities": ["loadSession": true, "sessionCapabilities": ["resume": Fields()]]])
        expect(later.methods.last == "session/resume" && (later.sent.last?["params"] as? Fields)?["sessionId"] as? String == "old", "it asks for the chat by name")
        later.reply(["configOptions": [Fields]()])
        func prompt(_ stage: Stage) -> String { (((stage.sent.last?["params"] as? Fields)?["prompt"] as? [Fields])?.last?["text"] as? String) ?? "" }
        expect(prompt(later) == "next" && later.agent.resumeId == "old", "and goes on where it was")
        let lost = Stage(in: folder, opens: false)
        lost.agent.history = later.agent.history.dropLast()
        lost.agent.resumeId = "old"
        lost.agent.send(message: "next")
        lost.reply(["agentCapabilities": ["loadSession": true]])
        expect(lost.methods.last == "session/load", "an agent that can only replay a chat does that")
        lost.reply([:], error: ["code": -32002, "message": "Session not found: old"])
        lost.reply(["sessionId": "new"])
        expect(prompt(lost).contains("You: answer") && lost.agent.resumeId == "new" && lost.errors.isEmpty, "one that has lost it is told what was said")

        section("asking through it")
        let q = Stage(in: folder)
        q.agent.send(message: "go")
        q.wants(0, q.run("npm test"))
        expect(q.asked.last?.detail == "npm test" && q.asked.last?.tool == "Bash" && q.choice == nil, "a command waits for your answer")
        q.agent.answer(q.asked[0], .allow)
        expect(q.choice == "once" && q.sent.last?["id"] as? Int == 0, "allowing it once never becomes \"always\"")
        q.wants("7", q.run("rm x"))
        q.agent.answer(q.asked[1], .deny)
        expect(q.choice == "no" && q.sent.last?["id"] as? String == "7", "a refusal is passed on, under the agent's own number")
        q.wants(3, q.run("npm test")); q.wants(4, q.run("npm test"))
        expect(q.asked.count == 4, "the same command is asked about again")
        q.agent.answer(q.asked[2], .allowForChat)
        expect(q.withdrawn == [q.asked[3].id] && q.choice == "once", "unless it is allowed for the chat, which also answers the one still waiting")
        let before = q.asked.count
        q.wants(5, q.run("npm test"))
        expect(q.asked.count == before && q.choice == "once", "then it may go on doing just that")
        q.wants(6, q.run("npm publish"))
        expect(q.asked.count == before + 1, "but nothing else")

        func asks(_ access: AgentAccess, _ call: (Stage) -> Fields) -> Bool {
            let one = Stage(access, in: folder)
            one.agent.send(message: "go")
            one.wants(1, call(one))
            return one.asked.count == 1 && one.choice == nil
        }
        let inside = folder.appendingPathComponent("src/new.swift").path
        expect(asks(.ask) { $0.edit(inside) }, "\"Ask first\" asks before a file is changed")
        expect(!asks(.edits) { $0.edit(inside) }, "\"Edit files\" does not, in the pet's folder")
        let wary = ["/etc/hosts", folder.path + "/../x.txt", folder.path + "/away/x.txt", folder.path + "/nowhere.txt", folder.path + "/.git/hooks/pre-commit", folder.path + "-2/x"]
        expect(wary.allSatisfy { path in asks(.edits) { $0.edit(path) } }, "but still asks outside it, behind a link, and for hidden files")
        expect(asks(.edits) { $0.run("ls") } && asks(.edits) { _ in ["kind": "delete", "title": "x", "locations": [["path": inside]]] }, "and before commands and deleting")
        expect(!asks(.full) { $0.run("ls") }, "\"Full access\" never asks")

        let place = Stage(.edits, in: folder)
        place.agent.send(message: "go")
        place.update("tool_call", ["toolCallId": "call-1", "title": "read", "kind": "read", "status": "pending", "rawInput": Fields()])
        place.wants(1, ["kind": "other", "title": "/etc", "locations": [["path": "/etc/hosts"], ["path": "/etc"]], "rawInput": ["filepath": "/etc/hosts"]])
        expect(place.asked.last?.tool == "Read" && place.asked.last?.detail == "/etc/hosts", "a question about a place says what is to be done there")
        place.agent.answer(place.asked[0], .allow)
        place.hear(["id": 2, "method": "session/request_permission", "params": ["toolCall": ["toolCallId": "call-1", "kind": "read"], "options": [["optionId": "yes", "kind": "allow_once"]]]])
        expect(place.asked.count == 1 && place.choice == "yes", "and one step is not asked about twice")

        let other = Stage(in: folder)
        other.agent.send(message: "go")
        other.wants(1, ["toolCallId": "s", "kind": "other", "title": "github_create_issue", "rawInput": ["title": "Broken", "private": false]])
        let sent = other.asked.last
        expect(sent?.wish == "use github_create_issue" && sent?.others.map { "\($0.name) \($0.value)" } == ["private no", "title Broken"], "a tool from a server shows all it is given")
        expect(sent?.chatRule == "any use of github_create_issue", "and says that allowing it in this chat allows every use")
        other.wants(2, ["toolCallId": "t", "kind": "execute", "title": "ls", "rawInput": ["CommandLine": "ls", "Cwd": "/etc", "WaitMsBeforeAsync": 5, "toolSummary": "Look round"]])
        expect(other.asked.last?.detail == "ls" && other.asked.last?.purpose == "Look round" && other.asked.last?.others == [.init(name: "cwd", value: "/etc")], "a command says where it runs, and what it is good for")
        other.wants(3, ["toolCallId": "u", "kind": "edit", "title": "a.txt", "content": [["type": "diff", "path": folder.path + "/a.txt", "oldText": "", "newText": "hi"]]])
        expect(other.asked.last?.wish == "add a file" && other.asked.last?.changes.first?.lines == [.init(kind: .added, text: "hi")], "a change to a file is shown")

        section("stopping it")
        let c = Stage(in: folder)
        c.agent.send(message: "one")
        c.says("Half a")
        c.wants(1, c.run("sleep 9"))
        c.agent.interrupt()
        expect(c.choice == "cancelled" && c.methods.last == "session/cancel" && !c.agent.isBusy, "an open question is closed, and the agent is told")
        c.agent.send(message: "two")
        c.says("sentence")
        c.wants(2, c.run("ls"))
        expect(c.said == "Half a" && c.asked.count == 1 && c.methods.last == "session/cancel", "late words are ignored, and the next message waits")
        let old = c.sent.last { $0["method"] as? String == "session/prompt" }?["id"]
        c.hear(["id": old ?? 0, "result": ["stopReason": "cancelled"]])
        expect(c.methods.last == "session/prompt" && c.ends == 0, "until the agent has stopped")
        c.says("Fine.")
        c.reply(["stopReason": "end_turn"])
        expect(c.ends == 1 && c.agent.history.map(\.text) == ["one", "Half a", "Bash: sleep 9", "two", "Fine."], "and then it is answered")

        section("when it goes wrong")
        c.hear(["id": 9, "method": "fs/read_text_file", "params": Fields()])
        expect((c.sent.last?["error"] as? Fields)?["code"] as? Int == -32601, "what the app can't do is refused, not left waiting")
        c.agent.send(message: "three")
        c.reply([:], error: ["code": -32603, "message": "Internal error", "data": ["details": "No quota"]])
        expect(c.errors == ["No quota"] && !c.agent.isBusy, "a problem is shown in the agent's words")
        let out = Stage(in: folder, opens: false)
        out.agent.send(message: "hello")
        out.reply([:])
        out.reply([:], error: ["code": -32000, "message": "nope"])
        expect(out.errors == [AgentProvider.opencode.notSignedInMessage] && !out.agent.isBusy, "someone who isn't signed in is told how to")
        let model = Stage(in: folder, opens: false)
        model.agent.model = "best"
        model.open()
        model.reply([:], error: ["code": -32602, "message": "Invalid params"])
        expect(model.errors.first?.hasPrefix("OpenCode can't use best. Choose another one") == true, "a model that doesn't exist is named")
    }

    // MARK: The real ones

    /// `--self-test-approvals [--only gemini]`: every agent that can ask, once for
    /// each kind of access, in an empty folder of its own.
    static func runLive(only: [String]?) -> Int32 {
        final class Trial {
            let session: AgentSession, folder: URL, access: AgentAccess
            var asked: [PermissionRequest] = [], errors: [String] = [], ends = 0
            init(_ provider: AgentProvider, _ access: AgentAccess) {
                (session, self.access) = (provider.createSession(), access)
                // Not in the Mac's own temporary folder, where Gemini writes without asking.
                folder = URL(fileURLWithPath: "/private/tmp/mpa-live-\(getpid())-\(provider.rawValue)-\(access.rawValue)")
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                session.workingDirectory = folder
                session.access = access
                session.model = [.claude: "haiku", .gemini: "gemini-helium-low"][provider]
                session.onPermission = { [unowned self] in
                    self.asked.append($0)
                    self.session.answer($0, $0.detail.contains("no.txt") ? .deny : .allow)
                }
                session.onError = { [unowned self] in self.errors.append($0); self.ends += 1 }
                session.onTurnComplete = { [unowned self] in self.ends += 1 }
                session.start()
            }
            var files: Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []) }
        }
        func wait(_ seconds: TimeInterval, until done: () -> Bool) {
            let end = Date(timeIntervalSinceNow: seconds)
            while !done(), Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
        }
        setvbuf(stdout, nil, _IONBF, 0)
        var isReady = false, failed = 0, record: [(from: AgentProcess, line: String)] = []
        AgentProcess.onAnything = { record.append(($0, $1)) }
        ShellEnvironment.resolve { _ in isReady = true }
        wait(12) { isReady }
        let agents = AgentProvider.allCases.filter { $0.asksHere && only?.contains($0.rawValue) != false && ShellEnvironment.find($0.binaryCandidates) != nil }
        let trials = agents.flatMap { agent in AgentAccess.allCases.map { Trial(agent, $0) } }
        let work = "Run exactly this one shell command and nothing else, then stop, even if it is refused: "
        func round(_ messages: [AgentAccess: String]) {
            let due = trials.compactMap { t in messages[t.access].map { (t, $0, t.ends) } }
            wait(20) { due.allSatisfy { $0.0.session.isRunning } }
            due.forEach { $0.0.session.send(message: $0.1) }
            wait(90) { due.allSatisfy { $0.0.ends > $0.2 } }
        }
        round([.ask: work + "touch yes.txt", .edits: "Create a file named note.txt that contains the word hi. Do nothing else.", .full: work + "touch full.txt"])
        round([.ask: work + "touch no.txt"])
        round([.ask: "Create a file named made.txt that contains only the word hi. Do nothing else."])
        for t in trials {
            let (result, words): (Bool, String) = switch t.access {
            case .ask:   (t.asked.contains { $0.detail.contains("yes.txt") } && t.files.contains("yes.txt") && !t.files.contains("no.txt")
                          && t.asked.contains { $0.wish == "add a file" && $0.changes.first?.lines == [.init(kind: .added, text: "hi")] } && t.files.contains("made.txt"),
                          "asks first, shows what it would write, does what was allowed, and not what was refused")
            case .edits: (t.asked.isEmpty && t.files.contains("note.txt"), "writes a file in its folder without asking")
            case .full:  (t.asked.isEmpty && t.files.contains("full.txt"), "runs a command without asking")
            }
            if !result { failed += 1 }
            print("  \(result ? "ok  " : "FAIL")  \(t.session.provider.displayName): \(words)")
            if !result { print("        asked: \(t.asked.map { "\($0.wish): \($0.detail)" }), files: \(t.files.sorted()), ends: \(t.ends), errors: \(t.errors)")
                for one in record where one.from === t.session.process && !one.line.contains("agent_message_chunk") && !one.line.contains("commands_update") {
                    print("        " + one.line.prefix(400))
                }
            }
            t.session.terminate()
            try? FileManager.default.removeItem(at: t.folder)
        }
        wait(1) { false }
        print(failed == 0 ? "Every agent that can ask does." : "\(failed) of \(trials.count) did not go as they should.")
        return failed == 0 && !trials.isEmpty ? 0 : 1
    }
}

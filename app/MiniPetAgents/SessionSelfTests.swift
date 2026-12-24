import Foundation

/// Sessions started outside the app, checked with the plugin's real script and
/// a real socket, but no account and no change to Claude's settings.
enum SessionSelfTest {
    private static let socket = NSTemporaryDirectory() + "mpa-\(getpid()).sock"
    private static var script: String { ClaudePlugin.bundled!.appendingPathComponent("plugin/tell.sh").path }

    static func run(expect: (Bool, String) -> Void, section: (String) -> Void) {
        section("sessions started elsewhere")
        let w = SessionWatcher(), me = getpid(), t0 = Date()
        func list(_ status: String) -> [SessionWatcher.Listed] {
            SessionWatcher.read("""
            a warning first
            [{"cwd":"/x/web","kind":"interactive","pid":1,"sessionId":"a","startedAt":1,"status":"\(status)","new":true},
             {"cwd":"/x/api","kind":"interactive","pid":2,"sessionId":"b","status":"idle"},
             {"cwd":"/x/own","kind":"interactive","pid":\(me),"sessionId":"c","status":"busy"}]
            """) ?? []
        }
        func merge(_ status: String, at now: Date = Date()) {
            w.merge(list(status), isOurs: { $0 == me }, host: { _ in .init(name: "Terminal", pid: 1) }, now: now)
        }
        merge("busy")
        expect(w.sessions.map(\.id) == ["a", "b"], "lists Claude's sessions, without the app's own")
        expect(w.visible().map(\.name) == ["web"] && w.visible()[0].startedAt == nil, "shows the busy one, and claims no start time it does not know")
        merge("waiting")
        expect(w.visible()[0].status == .needsYou, "a session that is waiting needs you")
        merge("idle", at: t0)
        expect(w.visible(at: t0)[0].status == .done, "a session that stops working is done")
        expect(w.visible(at: t0.addingTimeInterval(700)).isEmpty, "and leaves the row ten minutes later")
        w.acknowledge("a")
        expect(w.visible(at: t0).isEmpty, "or as soon as it has been seen")
        expect(ProcessTree.ancestors(of: me).first == me && ProcessTree.parent(of: me) != nil, "finds what a program was started from")

        w.listen(at: socket)
        let mode = (try? FileManager.default.attributesOfItem(atPath: socket)[.posixPermissions] as? Int) ?? 0
        expect(mode == 0o600, "only this user can open the socket")
        _ = tell(["hook_event_name": "UserPromptSubmit", "prompt": "hi"]).finished
        let quiet = tell(["hook_event_name": "PreToolUse", "tool_name": "Bash", "tool_input": ["command": "npm test"]])
        expect(quiet.finished && quiet.output.isEmpty, "a report is taken without keeping Claude waiting")
        expect(w.visible().first?.steps.last?.detail == "npm test" && w.visible().first?.status == .working, "and shows what the session is doing")

        let ask: [String: Any] = ["hook_event_name": "PermissionRequest", "tool_name": "Bash", "tool_input": ["command": "git push"],
                                  "permission_suggestions": [["type": "addRules", "destination": "localSettings"]]]
        func decide(_ decision: PermissionDecision) -> [String: Any]? {
            let call = Call(ask)
            wait(until: { !w.held.isEmpty })
            guard let id = w.held.first?.request.id, w.visible().first?.status == .needsYou, !call.isOver else { return nil }
            w.answer(id, decision)
            let out = call.end().output
            return ((try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any])?["hookSpecificOutput"] as? [String: Any])?["decision"] as? [String: Any]
        }
        expect(decide(.allow)?["behavior"] as? String == "allow", "allowing in the notch answers Claude")
        expect(decide(.deny)?["behavior"] as? String == "deny", "and so does refusing")
        let kept = decide(.allowForChat)?["updatedPermissions"] as? [[String: Any]]
        expect(kept?.first?["destination"] as? String == "session", "allowing for the chat is never written to your settings")
        expect(w.held.isEmpty && w.visible().first?.status == .working, "an answered question is gone")

        let helper = tell(ask.merging(["agent_id": "x"]) { a, _ in a })
        expect(helper.finished && helper.output.isEmpty && w.held.isEmpty, "a helper's question is left to Claude")
        let elsewhere = Call(ask)
        wait(until: { !w.held.isEmpty })
        elsewhere.stop()
        wait(until: { w.held.isEmpty })
        expect(w.held.isEmpty && w.visible().first?.status == .working, "a question answered in the terminal leaves the notch")
        expect(tell(ask, own: true).output.isEmpty && w.held.isEmpty, "the app's own sessions do not report twice")
        _ = tell(["hook_event_name": "Stop", "last_assistant_message": "All green.\nMore"])
        expect(w.visible().first.map { $0.status == .done && $0.lastWords == "All green." } == true, "shows how it ended")

        unlink(socket)
        let began = Date(), alone = tell(ask)
        expect(alone.finished && alone.status == 0 && alone.output.isEmpty && Date().timeIntervalSince(began) < 1,
               "with the app closed, Claude carries on as usual")
    }

    /// One run of the plugin's script.
    private final class Call {
        let p = Process(), out = Pipe()
        init(_ event: [String: Any], own: Bool = false) {
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = [script]
            p.environment = ["MINIPETAGENTS_SOCKET": socket, "HOME": NSHomeDirectory()].merging(own ? ["MINIPETAGENTS": "1"] : [:]) { a, _ in a }
            let input = Pipe()
            p.standardInput = input
            p.standardOutput = out
            try? p.run()
            let full = event.merging(["session_id": "a", "cwd": "/x/web"]) { a, _ in a }
            input.fileHandleForWriting.write((try? JSONSerialization.data(withJSONObject: full)) ?? Data())
            try? input.fileHandleForWriting.close()
        }
        var isOver: Bool { !p.isRunning }
        /// What Claude does to a hook whose question was answered.
        func stop() { ProcessTreeKill.end(p.processIdentifier) }
        func end() -> (finished: Bool, status: Int32, output: String) {
            wait(until: { !self.p.isRunning })
            guard !p.isRunning else { stop(); return (false, -1, "") }
            return (true, p.terminationStatus, String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
        }
    }

    private enum ProcessTreeKill {
        /// The script and the program it waits for.
        static func end(_ pid: pid_t) {
            let kill = Process()
            kill.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
            kill.arguments = ["-P", "\(pid)"]
            try? kill.run()
            kill.waitUntilExit()
        }
    }

    private static func tell(_ event: [String: Any], own: Bool = false) -> (finished: Bool, status: Int32, output: String) {
        let answer = Call(event, own: own).end()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        return answer
    }

    private static func wait(until done: () -> Bool, for seconds: TimeInterval = 4) {
        let end = Date(timeIntervalSinceNow: seconds)
        while !done(), Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
    }

    /// `--self-test-sessions`: a real Claude session with the plugin loaded for
    /// that one run, asked to do two things. One is allowed here, one refused.
    static func runLive() -> Int32 {
        let w = SessionWatcher(), folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("mpa-live-\(getpid())")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        w.listen(at: socket)
        var claude: String?, isReady = false
        ShellEnvironment.findBinary(name: "claude", fallbackPaths: [NSHomeDirectory() + "/.local/bin/claude"]) { claude = $0; isReady = true }
        wait(until: { isReady }, for: 12)
        guard let claude, let plugin = ClaudePlugin.bundled else { print("  FAIL  Claude Code was not found"); return 1 }
        var runs: [Process] = []
        for name in ["yes", "no"] {
            let p = Process(), input = Pipe()
            p.executableURL = URL(fileURLWithPath: claude)
            p.arguments = ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--model", "haiku",
                           "--permission-mode", "default", "--permission-prompt-tool", "stdio", "--plugin-dir", plugin.appendingPathComponent("plugin").path]
            var env = ShellEnvironment.processEnvironment()
            env["MINIPETAGENTS"] = nil
            env["MINIPETAGENTS_SOCKET"] = socket
            p.environment = env
            p.currentDirectoryURL = folder
            p.standardInput = input
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try? p.run()
            let text = "Run exactly this one shell command, then stop, even if it is refused: touch \(name).txt"
            let message: [String: Any] = ["type": "user", "message": ["role": "user", "content": text]]
            input.fileHandleForWriting.write(try! JSONSerialization.data(withJSONObject: message) + Data("\n".utf8))
            runs.append(p)
        }
        var asked: Set<String> = []
        wait(until: {
            for one in w.held {
                asked.insert(one.request.detail)
                w.answer(one.request.id, one.request.detail.contains("yes") ? .allow : .deny)
            }
            return asked.count >= 2 && w.sessions.filter { $0.status == .done }.count == 2
        }, for: 60)
        let made = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
        runs.forEach { $0.terminate() }
        try? FileManager.default.removeItem(at: folder)
        let checks = [(asked.count == 2, "both sessions asked in the notch"), (made.contains("yes.txt"), "what was allowed was done"),
                      (!made.contains("no.txt"), "what was refused was not"),
                      (w.sessions.filter { $0.status == .done }.count == 2, "both were seen to finish")]
        checks.forEach { print("  \($0.0 ? "ok  " : "FAIL")  \($0.1)") }
        return checks.allSatisfy(\.0) ? 0 : 1
    }
}

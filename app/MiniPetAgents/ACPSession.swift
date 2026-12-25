import Foundation

/// An agent that speaks the Agent Client Protocol: one JSON-RPC message per
/// line, in both directions. Several agents share it, and it lets them ask
/// before they act. https://agentclientprotocol.com
final class ACPSession: AgentSession {
    typealias Fields = [String: Any]

    /// How messages leave. The checks listen in here.
    lazy var say: (Fields) -> Void = { [weak self] in self?.process?.write($0) }

    private var lastId = 0
    private var waiting: [Int: (ACPSession, Fields, String?) -> Void] = [:]
    /// The agent's own name for this conversation.
    private var conversation: String?
    private var isOpen = false
    private var tries = 0
    private var takesPictures = false
    /// The message to send as soon as the agent is ready for it.
    private var queued: (text: String, files: [ChatAttachment])?
    /// The request the agent is answering, even if the pet was told to stop.
    private var turn: Int?
    /// What the pet is waiting for, and not left over from before a stop.
    private var isCurrent: Bool { turn != nil && isBusy && queued == nil }

    private var reply = "", replyId: String?
    private var calls: [String: Fields] = [:], begun: Set<String> = [], over: Set<String> = []
    private var questions: [String: (id: Any, options: [Fields], rule: String, call: String)] = [:]
    private var allowed: Set<String> = []
    private var total: Double?

    // MARK: Starting

    override func found() {
        (isOpen, turn, waiting) = (false, nil, [:])
        // Before it became Antigravity, Gemini had a flag for this instead.
        isRunning = launch([path.hasSuffix("/gemini") ? "--acp" : "acp"], environment: rules, takesInput: true)
        if isRunning { greet() }
    }

    /// OpenCode does as it likes unless it is told to ask. Looking around stays
    /// free, except in files that hold secrets. It can't put questions of its own
    /// to the app, so it has to ask those in words. Nor can its helpers, which
    /// would wait for good, so it does the work itself. With full access, the
    /// user's own rules for it still count.
    var rules: [String: String] {
        guard provider == .opencode else { return [:] }
        // It copies the folder before every message, to be able to go back. That
        // must not happen to somebody's whole home folder.
        let isHome = folder.standardizedFileURL == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        let copies = isHome ? ["OPENCODE_CONFIG_CONTENT": #"{"snapshot":false}"#] : [:]
        guard access != .full else { return copies }
        return copies.merging(["OPENCODE_PERMISSION": """
        {"*":"ask","read":{"*":"allow","*.env":"ask","*.env.*":"ask","*.env.example":"allow"},"glob":"allow","grep":"allow","list":"allow",\
        "lsp":"allow","skill":"allow","todowrite":"allow","todoread":"allow","task":"deny","question":"deny","plan_enter":"deny","plan_exit":"deny"}
        """]) { $1 }
    }

    func greet() {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        ask("initialize", ["protocolVersion": 1,
                           "clientCapabilities": ["fs": ["readTextFile": false, "writeTextFile": false], "terminal": false],
                           "clientInfo": ["name": "mini-pet-agents", "title": "Mini Pet Agents", "version": version]]) { me, can in
            let able = can["agentCapabilities"] as? Fields ?? [:]
            me.takesPictures = (able["promptCapabilities"] as? Fields)?["image"] as? Bool ?? false
            let way = (able["sessionCapabilities"] as? Fields)?["resume"] != nil ? "session/resume" : able["loadSession"] as? Bool == true ? "session/load" : nil
            let place: Fields = ["cwd": me.folder.path, "mcpServers": [Fields]()]
            guard let old = me.resumeId, let way else { return me.begin(in: place) }
            me.ask(way, place.merging(["sessionId": old]) { $1 }, orElse: { me, _ in me.begin(in: place) }) { me, answer in
                me.opened(answer, as: old)
            }
        }
    }

    private func begin(in place: Fields) {
        resumeId = nil
        ask("session/new", place) { me, answer in me.opened(answer, as: answer["sessionId"] as? String) }
    }

    private func opened(_ answer: Fields, as name: String?) {
        conversation = name
        process?.noteHelpers()
        var steps: [(method: String, params: Fields, problem: String)] = []
        // It may have been left in a mode that doesn't ask. What needs no asking
        // is decided here, the same way for every agent.
        let modes = answer["modes"] as? Fields, offered = modes?["availableModes"] as? [Fields] ?? []
        if modes?["currentModeId"] as? String != "default", offered.contains(where: { $0["id"] as? String == "default" }) {
            steps.append(("session/set_mode", ["modeId": "default"], "\(provider.displayName) could not be told to ask first."))
        }
        if let model {
            let listed = (answer["models"] as? Fields)?["availableModels"] as? [Fields] ?? []
            let isListed = listed.contains { $0["modelId"] as? String == model }
            steps.append((isListed ? "session/set_model" : "session/set_config_option",
                          isListed ? ["modelId": model] : ["configId": "model", "value": model],
                          "Model \(model) not found"))
        }
        prepare(steps[...])
    }

    private func prepare(_ steps: ArraySlice<(method: String, params: Fields, problem: String)>) {
        guard let step = steps.first else {
            (isOpen, tries) = (true, 0)
            onSessionReady?()
            return sendQueued()
        }
        ask(step.method, step.params.merging(["sessionId": conversation ?? ""]) { $1 }, orElse: { me, _ in me.giveUp(step.problem) }) { me, _ in
            me.prepare(steps.dropFirst())
        }
    }

    /// There is no conversation to be had. The next message tries again.
    private func giveUp(_ why: String) {
        process?.stop()
        process = nil
        (isRunning, isBusy, queued) = (false, false, nil)
        fail(why)
        onProcessExit?()
    }

    override func ended(_ status: Int32) {
        // Several that start at once can trip over each other.
        if !isOpen, tries < 2 {
            tries += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + .random(in: 0.2...0.8)) { [weak self] in
                if let self, self.isRunning, self.process == nil { self.found() }
            }
            return
        }
        flush()
        (turn, questions, tries) = (nil, [:], 0)
        super.ended(status)
    }

    // MARK: Talking

    override func send(message: String, attachments: [ChatAttachment] = []) {
        guard isRunning, !isBusy else { return }
        isBusy = true
        history.append(AgentMessage(role: .user, text: message))
        queued = (message, attachments)
        sendQueued()
    }

    private func sendQueued() {
        guard isOpen, turn == nil, let message = queued else { return }
        (queued, reply, replyId, total) = (nil, "", nil, nil)
        (calls, begun, over) = ([:], [], [])
        let words = recap + message.text
        resumeId = conversation
        let blocks = message.files.map { file -> Fields in
            switch file.kind {
            case .image(_, let png) where takesPictures: return ["type": "image", "mimeType": "image/png", "data": png.base64EncodedString()]
            case .image: return ["type": "text", "text": "[Image: \(file.filename)]"]
            case .text(let content): return ["type": "text", "text": "[\(file.filename)]\n\(content)"]
            }
        } + [["type": "text", "text": words]]
        turn = ask("session/prompt", ["sessionId": conversation ?? "", "prompt": blocks], orElse: { $0.answered([:], problem: $1) }) { $0.answered($1) }
    }

    private func answered(_ answer: Fields, problem: String? = nil) {
        let isLeftOver = !isCurrent
        turn = nil
        guard !isLeftOver else { return sendQueued() }
        flush()
        let name = provider.displayName
        switch answer["stopReason"] as? String {
        case _ where problem != nil: fail(problem ?? "")
        case "max_tokens"?:          fail("\(name) ran out of room for its answer.")
        case "max_turn_requests"?:   fail("\(name) stopped after too many steps. Tell it to go on if you want it to.")
        case "refusal"?:             fail("\(name) declined to go on with this.")
        default: break
        }
        let usage = answer["usage"] as? Fields
        if let used = TurnUsage.reported(inputTokens: usage?["inputTokens"] as? Int, outputTokens: usage?["outputTokens"] as? Int,
                                         costUSD: added(to: total)) {
            onUsage?(used)
        }
        finish()
    }

    override func interrupt() {
        guard isBusy else { return }
        flush()
        (isBusy, queued) = (false, nil)
        // It never got as far as the agent.
        guard let turn else { return }
        for question in questions.values { choose(question.id, question.options, []) }
        questions = [:]
        say(["jsonrpc": "2.0", "method": "session/cancel", "params": ["sessionId": conversation ?? ""]])
        // One that won't stop would carry on working unseen.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak process] in
            guard let self, let process, self.turn == turn, self.process === process else { return }
            process.stop()
            self.found()
        }
    }

    override func listModels(completion: @escaping ([String]) -> Void) {
        guard let path = ShellEnvironment.find(provider.binaryCandidates) else { return completion([]) }
        captureModelList(binaryPath: path, arguments: ["models"], environment: ShellEnvironment.processEnvironment(), completion: completion)
    }

    // MARK: The protocol

    @discardableResult
    private func ask(_ method: String, _ params: Fields, orElse: @escaping (ACPSession, String) -> Void = { $0.giveUp($1) },
                     then: @escaping (ACPSession, Fields) -> Void) -> Int {
        lastId += 1
        waiting[lastId] = { me, answer, problem in
            if let problem { orElse(me, problem) } else { then(me, answer) }
        }
        say(["jsonrpc": "2.0", "id": lastId, "method": method, "params": params])
        return lastId
    }

    override func parseLine(_ line: String) {
        guard let message = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? Fields else { return }
        let params = message["params"] as? Fields ?? [:]
        switch message["method"] as? String {
        case nil:
            guard let id = message["id"] as? Int, let then = waiting.removeValue(forKey: id) else { return }
            then(self, message["result"] as? Fields ?? [:], (message["error"] as? Fields).map(problem))
        case "session/update"?:
            if let update = params["update"] as? Fields { hear(update) }
        case "session/request_permission"?:
            if let id = message["id"] { question(id, params) }
        default:
            // An agent that gets no answer would wait for good.
            if let id = message["id"] { say(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found"]]) }
        }
    }

    private func problem(in error: Fields) -> String {
        if error["code"] as? Int == -32000 { return "Authentication required" }
        let data = error["data"] as? Fields
        return data?["details"] as? String ?? data?["message"] as? String ?? error["message"] as? String ?? "\(provider.displayName) ran into a problem."
    }

    private func hear(_ update: Fields) {
        switch update["sessionUpdate"] as? String {
        case "agent_message_chunk"?:
            guard isCurrent, let text = (update["content"] as? Fields)?["text"] as? String, !text.isEmpty else { return }
            let id = update["messageId"] as? String
            let new = reply.isEmpty || id == replyId ? text : "\n\n" + text
            (reply, replyId) = (reply + new, id)
            onText?(new)
        case "tool_call"?, "tool_call_update"?:
            guard isCurrent, let id = note(update) else { return }
            // First it is announced. What it is used on may only be known later.
            let status = update["status"] as? String ?? "pending"
            if status != "pending" { begin(id) }
            if status == "completed" || status == "failed" { end(id, isError: status == "failed") }
        case "available_commands_update"?:
            onProviderCommands?((update["availableCommands"] as? [Fields] ?? []).compactMap { $0["name"] as? String })
        case "usage_update"?:
            total = ((update["cost"] as? Fields)?["amount"] as? NSNumber)?.doubleValue ?? total
        default:
            break
        }
    }

    /// What it has said so far becomes a message of its own.
    private func flush() {
        let text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { history.append(AgentMessage(role: .assistant, text: text)) }
        reply = ""
    }

    // MARK: Tools

    /// Collects what is known about a tool, which arrives bit by bit.
    private func note(_ update: Fields) -> String? {
        guard let id = update["toolCallId"] as? String else { return nil }
        var call = calls[id] ?? ["name": update["name"] ?? update["title"] ?? "Tool"]
        for (key, new) in update where !(new is NSNull) {
            if let old = call[key] {
                // A question about a place leaves out what is to be done there.
                if new as? String == "other" || (new as? [Any])?.isEmpty == true { continue }
                if let old = old as? Fields, let new = new as? Fields { call[key] = old.merging(new) { $1 }; continue }
            }
            call[key] = new
        }
        calls[id] = call
        return id
    }

    private func begin(_ id: String) {
        guard begun.insert(id).inserted, let call = calls[id] else { return }
        flush()
        let (tool, input) = Self.describe(call)
        history.append(AgentMessage(role: .toolUse, text: "\(tool): \(PetConversation.summary(of: input))"))
        onToolUse?(tool, input)
    }

    private func end(_ id: String, isError: Bool) {
        guard over.insert(id).inserted, let call = calls[id] else { return }
        let said = (call["content"] as? [Fields] ?? []).compactMap { ($0["content"] as? Fields)?["text"] as? String }.first
        let summary = String((said ?? call["rawOutput"] as? String ?? PetConversation.summary(of: Self.describe(call).input)).prefix(80))
        history.append(AgentMessage(role: .toolResult, text: isError ? "ERROR: \(summary)" : summary))
        onToolResult?(summary, isError)
    }

    /// A tool and what it is used on, in the words the app uses for every agent.
    static func describe(_ call: Fields) -> (tool: String, input: Fields) {
        let title = call["title"] as? String ?? ""
        // "CommandLine", "filePath" and "file_path" are all the same here.
        let raw = Dictionary((call["rawInput"] as? Fields ?? [:]).map { ($0.key.lowercased().replacingOccurrences(of: "_", with: ""), $0.value) }) { a, _ in a }
        func first(_ keys: String...) -> String { keys.lazy.compactMap { raw[$0] as? String }.first { !$0.isEmpty } ?? title }
        let place = ((call["locations"] as? [Fields])?.first?["path"] as? String) ?? first("filepath", "path", "absolutepath", "targetfile")
        switch call["kind"] as? String {
        case "execute"?: return ("Bash", ["command": first("command", "commandline")])
        case "read"?:    return ("Read", ["file_path": place])
        case "edit"?:    return ("Edit", ["file_path": place])
        case "delete"?:  return ("Delete", ["file_path": place])
        case "move"?:    return ("Move", ["file_path": place])
        case "search"?:  return ("Search", ["pattern": first("pattern", "query")])
        case "fetch"?:   return ("WebFetch", ["url": first("url", "query")])
        default:         return (call["name"] as? String ?? title, ["description": title])
        }
    }

    /// What a tool is given besides, such as the folder a command runs in.
    private static func everything(in call: Fields, besides input: Fields) -> Fields {
        var all = input, known = Set(input.values.compactMap { $0 as? String })
        if let title = input["description"] as? String, title == call["name"] as? String ?? title { all["description"] = nil }
        for (key, value) in call["rawInput"] as? Fields ?? [:] {
            switch key {
            // How long to wait, and what the agent itself thinks of it.
            case "WaitMsBeforeAsync", "SafeToAutoRun", "toolAction": continue
            case "toolSummary", "description": all["description"] = value
            default: if (value as? String).map({ known.insert($0).inserted }) != false { all[key] = value }
            }
        }
        return all
    }

    // MARK: Asking first

    private func question(_ id: Any, _ params: Fields) {
        let options = params["options"] as? [Fields] ?? []
        guard isCurrent, let update = params["toolCall"] as? Fields, let tool = note(update), let call = calls[tool] else { return choose(id, options, []) }
        begin(tool)
        let rule = rule(for: call), (what, input) = Self.describe(call)
        if access == .full || !allowed.isDisjoint(with: [rule.key, tool + rule.key]) || (access == .edits && rule.key == Self.edits) {
            return choose(id, options, ["allow_once"])
        }
        let name = "\(conversation ?? "")-\(id)"
        questions[name] = (id, options, rule.key, tool)
        let changes = (call["content"] as? [Fields] ?? []).compactMap { one -> FileChange? in
            guard one["type"] as? String == "diff", let path = one["path"] as? String, let new = one["newText"] as? String else { return nil }
            // OpenCode sends an empty old text for a file that isn't there yet.
            let old = (one["oldText"] as? String).flatMap { $0.isEmpty && !FileManager.default.fileExists(atPath: path) ? nil : $0 }
            return FileChange(path: path, old: old, new: new)
        }
        onPermission?(PermissionRequest(id: name, provider: provider, tool: what, input: Self.everything(in: call, besides: input),
                                        chatRule: rule.words, changes: changes))
    }

    override func answer(_ request: PermissionRequest, _ decision: PermissionDecision) {
        guard let asked = questions.removeValue(forKey: request.id) else { return }
        if case .deny = decision { return choose(asked.id, asked.options, ["reject_once", "reject_always"]) }
        choose(asked.id, asked.options, ["allow_once"])
        // It may ask twice about one command: for where, and for what. A change
        // to a file is only shown with the second question, so that one stays.
        if request.tool != "Edit" { allowed.insert(asked.call + asked.rule) }
        guard case .allowForChat = decision else { return }
        staysOn = true
        allowed.insert(asked.rule)
        for (name, other) in questions where other.rule == asked.rule {
            questions[name] = nil
            choose(other.id, other.options, ["allow_once"])
            onPermissionWithdrawn?(name)
        }
    }

    /// Never "always", which some agents write into the user's own settings.
    /// What was allowed for this chat is remembered here, and gone afterwards.
    private func choose(_ id: Any, _ options: [Fields], _ kinds: [String]) {
        let option = kinds.lazy.compactMap { kind in options.first { $0["kind"] as? String == kind }?["optionId"] }.first
        let outcome: Fields = option.map { ["outcome": "selected", "optionId": $0] } ?? ["outcome": "cancelled"]
        say(["jsonrpc": "2.0", "id": id, "result": ["outcome": outcome]])
    }

    private static let edits = "edits"

    /// What "Allow in this chat" goes on allowing.
    private func rule(for call: Fields) -> (key: String, words: String) {
        let (tool, input) = Self.describe(call)
        if tool == "Edit", staysInFolder(call) {
            return (Self.edits, "changes to files in \(workingDirectory?.lastPathComponent ?? "your home folder")")
        }
        let words = switch tool {
        case "Bash": "this command"
        case "Edit", "Read", "Delete", "Move", "Search", "WebFetch": "this again"
        default: "any use of \(tool)"
        }
        return ("\(tool) \(PetConversation.summary(of: input))", words)
    }

    /// Whether all it changes is in the pet's folder and in plain sight. Hidden
    /// files can hold settings that run code, so those are always asked about.
    private func staysInFolder(_ call: Fields) -> Bool {
        let paths = [call["locations"], call["content"]].flatMap { ($0 as? [Fields] ?? []).compactMap { $0["path"] as? String } }
        let home = Self.realPath(folder.path)
        return !paths.isEmpty && paths.allSatisfy { path in
            guard let real = Self.realPath(path.hasPrefix("/") ? path : folder.path + "/" + path), let home, real.hasPrefix(home + "/") else { return false }
            return !real.dropFirst(home.count).contains("/.")
        }
    }

    /// Where a path really leads. The file itself may not exist yet, but its
    /// folder, or one above it, does. Nil for a link to nowhere.
    static func realPath(_ path: String) -> String? {
        var url = URL(fileURLWithPath: path).standardizedFileURL, rest = ""
        while true {
            if let real = realpath(url.path, nil) {
                defer { free(real) }
                return String(cString: real) + rest
            }
            guard url.path != "/", (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) == nil else { return nil }
            rest = "/" + url.lastPathComponent + rest
            url.deleteLastPathComponent()
        }
    }
}

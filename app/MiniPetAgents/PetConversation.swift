import Foundation

/// One pet's conversation with its agent: the session, the transcript, and
/// what the agent is doing right now.
///
/// This used to live inside the pet's desktop window, so a pet with no window
/// could not work, and the notch could only show pets that were also standing
/// on the desktop. A conversation belongs to the pet. The desktop chat and the
/// notch are two views of it, and either can be open, both, or neither.
final class PetConversation {

    enum Event {
        case began(String)
        case text(String)
        case toolUse(name: String, summary: String)
        case toolResult(String, isError: Bool)
        case usage(TurnUsage)
        case commands([String])
        case finished
        case failed(String)
        /// The message was not sent. The turn that is running is unaffected.
        case refused(String)
        case stopped
        /// The agent is waiting for permission or an answer.
        case asked(PermissionRequest)
        case answered(String)
        case exited(String)
        /// A different transcript is now loaded.
        case replaced
    }

    /// Posted on the main thread after any change, with the conversation as
    /// the object.
    static let didChange = Notification.Name("PetConversation.didChange")

    private static var all: [String: PetConversation] = [:]

    static func of(_ slug: String) -> PetConversation {
        if let known = all[slug] { return known }
        let made = PetConversation(slug: slug)
        all[slug] = made
        return made
    }

    /// The pet was uninstalled, or the app is quitting.
    static func end(_ slug: String) { all.removeValue(forKey: slug)?.reset() }
    static func endAll() { Array(all.keys).forEach(end) }

    let slug: String
    private(set) var session: AgentSession?
    private(set) var sessionId: String?
    private(set) var commands: [String] = []
    /// The chat as it was last saved or read.
    private var saved: SavedChat?
    private var leaving: DispatchWorkItem?
    static var patience: TimeInterval = 600

    private(set) var status: PetStatus = .idle
    private(set) var turnStartedAt: Date?
    private(set) var turnEndedAt: Date?
    private(set) var tool: (name: String, detail: String)?
    /// What the agent has done this turn, oldest first.
    private(set) var steps: [Step] = []
    struct Step: Equatable { let tool: String; let detail: String }
    private(set) var usage: TurnUsage?
    private(set) var failure: String?
    /// The reply so far, before the CLI has sent the finished message.
    private(set) var streaming = ""
    private(set) var turnId = UUID()
    /// Questions waiting for the user, oldest first.
    private(set) var pending: [PermissionRequest] = []

    private var activityTurn: UUID?
    private var observers: [(owner: () -> AnyObject?, handler: (Event) -> Void)] = []

    private init(slug: String) { self.slug = slug }

    /// With a stand-in for the agent, so that the tests need no real one.
    init(slug: String, session: AgentSession) {
        self.slug = slug
        self.session = session
        wire(session)
    }

    var provider: AgentProvider { AgentProvider.resolved(for: slug) }
    var isBusy: Bool { session?.isBusy ?? false }
    /// True from the moment a message is sent. The agent itself is only busy
    /// once it has started, which can take seconds the first time.
    private var isTaken: Bool { isBusy || status == .working || status == .needsYou }
    var workingDirectory: URL? { PetLibrary.preferredWorkingDirectory(for: slug) }

    var messages: [AgentMessage] { session?.history ?? chat.messages }

    /// The one that was open, or else the latest.
    private var chat: SavedChat {
        if let saved { return saved }
        if sessionId == nil { sessionId = HistoryStore.listSessions(key: historyKey).first?.id }
        let found = sessionId.map { HistoryStore.load(key: historyKey, sessionId: $0) } ?? SavedChat()
        saved = found
        return found
    }

    var historyKey: String { key(for: provider) }

    private func key(for provider: AgentProvider) -> String { "\(slug.isEmpty ? "unknown" : slug)-\(provider.rawValue)" }

    // MARK: Observing

    /// The handler lives as long as `owner` does.
    func observe(_ owner: AnyObject, _ handler: @escaping (Event) -> Void) {
        observers.removeAll { $0.owner() == nil || $0.owner() === owner }
        observers.append(({ [weak owner] in owner }, handler))
    }

    private func emit(_ event: Event) {
        observers.removeAll { $0.owner() == nil }
        observers.forEach { $0.handler(event) }
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    // MARK: Talking

    func send(_ message: String, attachments: [ChatAttachment] = []) {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !attachments.isEmpty else { return }
        guard !isTaken else {
            emit(.refused("Still working on the last message. Stop it first, or wait."))
            return
        }
        ensureSession()
        guard let session else { return }
        // Opened on send rather than on the first event, so a turn that dies
        // before saying anything still leaves a record.
        activityTurn = ActivityStore.shared.beginTurn(petSlug: slug, provider: provider, prompt: text)
        turnId = UUID()
        turnStartedAt = Date()
        turnEndedAt = nil
        tool = nil
        steps = []
        usage = nil
        failure = nil
        streaming = ""
        status = .working
        emit(.began(text))
        whenReady(session) { $0.send(message: text, attachments: attachments) }
    }

    /// Finding the CLI means asking the login shell for its PATH, which takes
    /// a moment the first time. A message sent meanwhile used to be dropped
    /// without a word.
    private func whenReady(_ session: AgentSession, tries: Int = 100,
                           _ action: @escaping (AgentSession) -> Void) {
        if session.isRunning { return action(session) }
        guard self.session === session, status == .working else { return }
        guard tries > 0 else {
            settle(.failed, message: "\(provider.displayName) did not start.")
            return emit(.failed("\(provider.displayName) did not start."))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.whenReady(session, tries: tries - 1, action)
        }
    }

    func stop() {
        guard let session, isTaken else { return }
        session.interrupt()
        settle(.stopped)
        save()
        emit(.stopped)
    }

    func answer(_ id: String, _ decision: PermissionDecision) {
        guard let i = pending.firstIndex(where: { $0.id == id }) else { return }
        let request = pending.remove(at: i)
        session?.answer(request, decision)
        withdrawn(id)
    }

    private func withdrawn(_ id: String) {
        pending.removeAll { $0.id == id }
        if status == .needsYou, pending.isEmpty { status = .working }
        emit(.answered(id))
    }

    /// Clear a finished or failed state once the user has seen it.
    func acknowledge() {
        guard status == .done || status == .failed || status == .stopped else { return }
        status = .idle
        emit(.replaced)
    }

    // MARK: Sessions

    func ensureSession() {
        guard session == nil else { return }
        let new = provider.createSession(), chat = chat
        if sessionId == nil { sessionId = HistoryStore.newSessionId() }
        new.history = chat.messages
        new.workingDirectory = workingDirectory
        // In another folder it starts afresh, and is told what was said.
        if chat.folder == new.folder.path { (new.resumeId, new.spent) = (chat.agentId, chat.spent) }
        new.model = PetLibrary.preferredModel(for: slug)
        new.access = PetLibrary.access(for: slug)
        session = new
        wire(new)
        new.start()
        leaveLater()
    }

    /// Between messages some agents still take hundreds of megabytes. After a
    /// while they may leave, since they come back knowing what was said.
    private func leaveLater() {
        leaving?.cancel()
        let leave = DispatchWorkItem { [weak self] in
            guard let self, let session = self.session, !self.isTaken else { return }
            guard session.mayLeave else { return session.process == nil ? () : self.leaveLater() }
            self.save()
            session.terminate()
            self.session = nil
        }
        leaving = leave
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.patience, execute: leave)
    }

    func startNew() {
        endProcess()
        sessionId = HistoryStore.newSessionId()
        clearTurn()
        emit(.replaced)
    }

    func load(id: String) {
        guard id != sessionId else { return }
        endProcess()
        sessionId = id
        clearTurn()
        emit(.replaced)
    }

    /// The model, the folder or what it may do changed. An agent only takes that
    /// in when it starts, so the next message starts it again, in the same chat.
    func restart() {
        endProcess()
        clearTurn()
        emit(.replaced)
    }

    /// Forget the session entirely, for example after switching provider.
    func reset() {
        endProcess()
        sessionId = nil
        commands = []
        clearTurn()
        emit(.replaced)
    }

    func deleteCurrent() {
        let old = sessionId
        startNew()
        if let old { HistoryStore.delete(key: historyKey, sessionId: old) }
    }

    func clearHistory() {
        startNew()
        for s in HistoryStore.listSessions(key: historyKey) {
            HistoryStore.delete(key: historyKey, sessionId: s.id)
        }
    }

    func save() {
        guard let session, let id = sessionId, !session.history.isEmpty else { return }
        let chat = SavedChat(messages: session.history, agentId: session.resumeId, folder: session.folder.path, spent: session.spent)
        saved = chat
        // By now the pet may have been given another agent.
        HistoryStore.save(key: key(for: session.provider), sessionId: id, chat)
    }

    private func endProcess() {
        if status == .working || status == .needsYou {
            settle(.stopped)
            save()
        }
        leaving?.cancel()
        session?.terminate()
        (session, saved) = (nil, nil)
    }

    private func clearTurn() {
        status = .idle
        pending = []
        turnStartedAt = nil
        turnEndedAt = nil
        tool = nil
        steps = []
        usage = nil
        failure = nil
        streaming = ""
    }

    // MARK: Events from the CLI

    private func wire(_ s: AgentSession) {
        // Every callback checks that it came from the current session. A
        // process that was replaced can still deliver a last line. Both sides
        // are held weakly: the session keeps these closures, so holding it
        // here would keep every replaced session alive for good.
        let on: (@escaping (PetConversation) -> Void) -> Void = { [weak self, weak s] body in
            guard let self, let s, self.session === s else { return }
            body(self)
        }
        s.onText = { text in
            on { $0.streaming += text; $0.emit(.text(text)) }
        }
        s.onToolUse = { name, input in
            on { me in
                let summary = Self.summary(of: input)
                me.tool = (name, summary)
                me.steps.append(Step(tool: name, detail: summary))
                if me.steps.count > 40 { me.steps.removeFirst() }
                me.streaming = ""
                if let turn = me.activityTurn {
                    ActivityStore.shared.noteTool(name, detail: summary, for: turn)
                }
                me.emit(.toolUse(name: name, summary: summary))
            }
        }
        s.onToolResult = { summary, isError in
            on { $0.emit(.toolResult(summary, isError: isError)) }
        }
        s.onUsage = { usage in
            on { me in
                me.usage = usage + me.usage
                // Some CLIs report usage just after they report the end.
                if let turn = me.activityTurn ?? me.lastTurn {
                    ActivityStore.shared.noteUsage(usage, for: turn)
                }
                me.emit(.usage(usage))
            }
        }
        s.onProviderCommands = { names in
            on { $0.commands = names; $0.emit(.commands(names)) }
        }
        s.onError = { text in
            on { $0.settle(.failed, message: text); $0.save(); $0.emit(.failed(text)) }
        }
        s.onTurnComplete = {
            on { me in
                me.save()
                // Codex and Copilot report a failure and then the end of the
                // turn. The failure is the part the user needs to see.
                guard me.status != .failed else { return }
                me.settle(.done)
                me.emit(.finished)
            }
        }
        s.onPermission = { request in
            on { me in
                me.pending.append(request)
                me.status = .needsYou
                me.emit(.asked(request))
            }
        }
        s.onPermissionWithdrawn = { id in
            on { $0.withdrawn(id) }
        }
        s.onProcessExit = {
            on { me in
                if me.status == .working || me.status == .needsYou {
                    me.settle(.failed, message: "\(me.provider.displayName) stopped unexpectedly.")
                }
                me.save()
                me.session = nil
                me.emit(.exited(me.provider.displayName))
            }
        }
    }

    private var lastTurn: UUID?

    private func settle(_ outcome: PetStatus, message: String? = nil) {
        status = outcome
        pending = []
        turnEndedAt = Date()
        streaming = ""
        failure = message
        leaveLater()
        guard let turn = activityTurn else { return }
        lastTurn = turn
        activityTurn = nil
        switch outcome {
        case .failed: ActivityStore.shared.fail(turn, message: message ?? "Failed", provider: provider)
        case .stopped: ActivityStore.shared.stop(turn)
        default: ActivityStore.shared.complete(turn, reply: session?.history.last { $0.role == .assistant }?.text)
        }
    }

    /// The one detail of a tool call worth showing on a single line.
    static func summary(of input: [String: Any]) -> String {
        for key in ["command", "file_path", "path", "pattern", "query", "url", "description"] {
            if let value = input[key] as? String, !value.isEmpty { return value }
        }
        return input.keys.sorted().prefix(3).joined(separator: ", ")
    }
}

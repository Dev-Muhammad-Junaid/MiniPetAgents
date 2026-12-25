import AppKit

/// Claude Code sessions the user started somewhere else: in a terminal, an
/// editor or the Claude app.
///
/// `claude agents --json` says what is running and needs no set-up. Claude
/// touches a file whenever a session changes, so this waits for that and only
/// then asks. The optional plugin adds what a session is doing right now, and
/// lets its questions be answered from the notch.
final class SessionWatcher {
    static let shared = SessionWatcher()
    static let didChange = Notification.Name("SessionWatcher.didChange")

    struct Host: Equatable { let name: String; let pid: pid_t }

    struct Session: Equatable, Identifiable {
        let id: String
        var folder: String
        var host: Host?
        /// Which of the original pets stands in for it.
        var look: String
        var status: PetStatus = .idle
        /// Unknown for a turn that was already running when first seen.
        var startedAt: Date?
        var endedAt: Date?
        var turn = UUID()
        var steps: [PetConversation.Step] = []
        var lastWords: String?

        var name: String { folder == NSHomeDirectory() ? "Home" : (folder as NSString).lastPathComponent }
        var place: String { host.map { "in \($0.name)" } ?? "in the background" }
    }

    /// What `claude agents --json` prints, as far as it is needed here.
    struct Listed: Decodable {
        let sessionId: String?
        let id: String?
        let cwd: String
        let pid: Int32?
        let status: String?
        let state: String?

        var petStatus: PetStatus {
            switch status ?? state ?? "" {
            case "busy", "working":    return .working
            case "waiting", "blocked": return .needsYou
            case "failed":             return .failed
            default:                   return .idle
            }
        }
    }

    struct Held { let session: String; let request: PermissionRequest; let call: HookCall }

    private(set) var sessions: [Session] = []
    private(set) var held: [Held] = []
    private var server: HookServer?
    private var stream: FSEventStreamRef?
    private var binary: String?
    private var isLooking = false, looksAgain = false
    private var pulse: Timer?

    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MiniPetAgents")
    }

    // MARK: Watching

    /// Follows the settings; safe to call again when they change.
    func start() {
        if NotchSettings.watchesSessions, stream == nil { watch() }
        if !NotchSettings.watchesSessions { stop() }
        let listens = NotchSettings.watchesSessions && NotchSettings.answersSessions
        if listens, server == nil { listen(at: Self.folder.appendingPathComponent("claude.sock").path) }
        if !listens { server = nil; held = [] }
        look()
    }

    private func stop() {
        if let stream { FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream) }
        stream = nil
        guard !sessions.isEmpty else { return }
        sessions = []
        changed()
    }

    func listen(at path: String) {
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        server = HookServer(path: path) { [weak self] event, call in self?.heard(event, call) }
    }

    private func watch() {
        let config = ShellEnvironment.processEnvironment()["CLAUDE_CONFIG_DIR"] ?? NSHomeDirectory() + "/.claude"
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        stream = FSEventStreamCreate(nil, { _, info, _, _, _, _ in
            guard let info else { return }
            Unmanaged<SessionWatcher>.fromOpaque(info).takeUnretainedValue().look()
        }, &context, [config + "/sessions"] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1,
           FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents))
        guard let stream else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
    }

    /// Ask Claude what is running. Never more than once a second.
    func look() {
        guard stream != nil else { return }
        guard !isLooking else { looksAgain = true; return }
        isLooking = true
        Task { @MainActor in
            if binary == nil { binary = await AgentCheck.find(.claude) }
            if let binary, let r = await Subprocess.run(binary, ["agents", "--json"]), let listed = Self.read(r.output) {
                merge(listed, isOurs: { ProcessTree.ancestors(of: $0).contains(getpid()) }, host: ProcessTree.app(running:))
            }
            try? await Task.sleep(for: .seconds(1))
            isLooking = false
            if looksAgain { looksAgain = false; look() }
        }
    }

    static func read(_ output: String) -> [Listed]? {
        guard let start = output.firstIndex(of: "["), let end = output.lastIndex(of: "]"), start < end else { return nil }
        return try? JSONDecoder().decode([Listed].self, from: Data(output[start...end].utf8))
    }

    func merge(_ listed: [Listed], isOurs: (pid_t) -> Bool, host: (pid_t) -> Host?, now: Date = Date()) {
        var found: [String: Session] = [:], order: [String] = []
        for one in listed {
            guard let id = one.sessionId ?? one.id, !(one.pid.map(isOurs) ?? false) else { continue }
            var s = sessions.first { $0.id == id } ?? Session(id: id, folder: one.cwd, look: pickLook(besides: found.values.map(\.look)))
            s.folder = one.cwd
            s.host = one.pid.flatMap(host)
            let isNew = !sessions.contains { $0.id == id }
            switch one.petStatus {
            case .idle: if s.status == .working || s.status == .needsYou { s.status = .done; s.endedAt = now }
            case .working where s.status != .working && s.status != .needsYou:
                begin(&s, at: isNew ? nil : now)
            case let other: s.status = other
            }
            found[id] = s
            order.append(id)
        }
        // Everyone keeps their place in the row; newcomers join at the end.
        let kept = sessions.map(\.id).filter { found[$0] != nil }
        let next = (kept + order.filter { !kept.contains($0) }).compactMap { found[$0] }
        guard next != sessions else { return }
        sessions = next
        changed()
    }

    private func begin(_ s: inout Session, at time: Date?) {
        s.status = .working
        s.startedAt = time
        s.endedAt = nil
        s.turn = UUID()
        s.steps = []
        s.lastWords = nil
    }

    /// Someone the user does not already have as a pet, if there is one left.
    private func pickLook(besides others: [String]) -> String {
        let taken = Set(sessions.map(\.look) + others)
        let free = Welcome.starters.filter { !taken.contains($0) }
        return free.first { PetLibrary.shared.pet(slug: $0) == nil } ?? free.first
            ?? Welcome.starters[(sessions.count + others.count) % Welcome.starters.count]
    }

    /// Worth a place in the notch: working, waiting, or finished a moment ago.
    func visible(at now: Date = Date()) -> [Session] {
        let worth = sessions.filter { s in
            switch s.status {
            case .working, .needsYou: return true
            case .done, .failed:      return now.timeIntervalSince(s.endedAt ?? .distantPast) < 600
            default:                  return false
            }
        }
        let top = Set(worth.sorted { $0.status.urgency > $1.status.urgency }.prefix(6).map(\.id))
        return worth.filter { top.contains($0.id) }
    }

    /// Seen is seen: a finished session gives up its place.
    func acknowledge(_ id: String) {
        guard let i = sessions.firstIndex(where: { $0.id == id }), [.done, .failed].contains(sessions[i].status) else { return }
        sessions[i].status = .idle
        changed()
    }

    /// Bring the app it runs in to the front.
    func goTo(_ id: String) {
        guard let host = sessions.first(where: { $0.id == id })?.host else { return }
        NSRunningApplication(processIdentifier: host.pid)?.activate()
    }

    // MARK: The plugin

    func heard(_ event: [String: Any], _ call: HookCall) {
        guard let id = event["session_id"] as? String, let name = event["hook_event_name"] as? String,
              // Helpers inside a session: while a hook waits on one of those,
              // Claude hides its own question, so never keep it waiting.
              event["agent_id"] == nil else { return call.finish() }
        let folder = event["cwd"] as? String ?? NSHomeDirectory()
        let i = sessions.firstIndex { $0.id == id } ?? {
            guard name != "SessionEnd" else { return nil }
            sessions.append(Session(id: id, folder: folder, look: pickLook(besides: [])))
            look()
            return sessions.count - 1
        }()
        guard let i else { return call.finish() }
        let tool = event["tool_name"] as? String, input = event["tool_input"] as? [String: Any] ?? [:]
        // Anything but a new question means the last one was settled.
        letGo { $0.session == id }

        switch name {
        case "UserPromptSubmit":
            begin(&sessions[i], at: Date())
        case "PreToolUse":
            if sessions[i].status != .working { begin(&sessions[i], at: nil) }
            sessions[i].steps = (sessions[i].steps + [.init(tool: tool ?? "", detail: PetConversation.summary(of: input))]).suffix(3)
        case "PostToolUse":
            sessions[i].status = .working
        case "PermissionRequest":
            sessions[i].status = .needsYou
            held.append(Held(session: id, request: PermissionRequest(id: "\(id)-\(UUID().uuidString)", provider: .claude, tool: tool ?? "Tool",
                             input: input, suggestions: event["permission_suggestions"] as? [[String: Any]] ?? []), call: call))
            checkHeld()
            return changed()
        case "Stop", "StopFailure":
            sessions[i].status = name == "Stop" ? .done : .failed
            sessions[i].endedAt = Date()
            sessions[i].lastWords = (event["last_assistant_message"] as? String).map(ActivityStore.firstLine)
        case "SessionEnd":
            sessions.remove(at: i)
        default: break
        }
        call.finish()
        changed()
    }

    func answer(_ requestId: String, _ decision: PermissionDecision) {
        guard let one = held.first(where: { $0.request.id == requestId }) else { return }
        one.call.finish(["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": one.request.reply(decision)] as [String: Any]])
        held.removeAll { $0.request.id == requestId }
        if let i = sessions.firstIndex(where: { $0.id == one.session }) { sessions[i].status = .working }
        changed()
    }

    private func letGo(_ which: (Held) -> Bool) {
        held.filter(which).forEach { $0.call.finish() }
        held.removeAll(where: which)
    }

    /// While a question is open, notice when it is answered where it was asked.
    private func checkHeld() {
        pulse?.invalidate()
        pulse = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            guard let self, !self.held.isEmpty else { return timer.invalidate() }
            let over = self.held.filter(\.call.isOver)
            guard !over.isEmpty else { return }
            for one in over {
                self.letGo { $0.request.id == one.request.id }
                if let i = self.sessions.firstIndex(where: { $0.id == one.session }) { self.sessions[i].status = .working }
            }
            self.changed()
        }
        pulse?.tolerance = 0.3
    }

    private func changed() { NotificationCenter.default.post(name: Self.didChange, object: self) }
}

/// Which app a program was started from.
enum ProcessTree {
    static func parent(of pid: pid_t) -> pid_t? {
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }

    static func ancestors(of pid: pid_t) -> [pid_t] {
        var all = [pid]
        while all.count < 32, let next = parent(of: all[all.count - 1]), next > 1 { all.append(next) }
        return all
    }

    static func app(running pid: pid_t) -> SessionWatcher.Host? {
        for one in ancestors(of: pid) {
            if let app = NSRunningApplication(processIdentifier: one), app.activationPolicy == .regular {
                return .init(name: app.localizedName ?? "its app", pid: one)
            }
        }
        return nil
    }
}

/// Adds the plugin to Claude Code, or takes it out again, with Claude's own
/// commands. The user's settings file is never edited from here.
enum ClaudePlugin {
    static let name = "mini-pet-agents", market = "mini-pet-agents-app"
    static var bundled: URL? { Bundle.main.url(forResource: "ClaudePlugin", withExtension: nil) }

    /// Returns what went wrong, or nil.
    static func set(_ isOn: Bool) async -> String? {
        guard let claude = await AgentCheck.find(.claude) else { return "Claude Code was not found on this Mac." }
        if isOn {
            guard let bundled else { return "The plugin is missing from this copy of the app." }
            // Installed from a copy, since the app itself may be moved.
            let copy = SessionWatcher.folder.appendingPathComponent("ClaudePlugin"), files = FileManager.default
            do {
                try files.createDirectory(at: SessionWatcher.folder, withIntermediateDirectories: true)
                if files.fileExists(atPath: copy.path) { try files.removeItem(at: copy) }
                try files.copyItem(at: bundled, to: copy)
            } catch { return error.localizedDescription }
            return problem(await Subprocess.run(claude, ["plugin", "install", name, "--marketplace", copy.path, "-s", "user", "-y"], timeout: 40))
        }
        let removed = await Subprocess.run(claude, ["plugin", "uninstall", "\(name)@\(market)", "-s", "user", "-y"], timeout: 40)
        _ = await Subprocess.run(claude, ["plugin", "marketplace", "remove", market], timeout: 20)
        return problem(removed)
    }

    private static func problem(_ r: Subprocess.Result?) -> String? {
        guard let r else { return "Claude Code did not start." }
        return r.status == 0 ? nil : ActivityStore.firstLine(r.output.isEmpty ? "Claude Code refused the change." : r.output)
    }
}

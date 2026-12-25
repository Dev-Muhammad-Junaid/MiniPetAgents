import Foundation
import AppKit

// MARK: - Provider

enum AgentProvider: String, CaseIterable, Codable {
    case claude, codex, cursor, gemini, copilot, opencode

    private static let defaultsKey = "selectedProvider"

    static var current: AgentProvider {
        get {
            UserDefaults.standard.string(forKey: defaultsKey).flatMap(AgentProvider.init) ?? .claude
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey)
        }
    }

    /// Whether the default has been picked, or is only the one we start with.
    static var isChosen: Bool { UserDefaults.standard.string(forKey: defaultsKey) != nil }

    /// The provider a pet really uses: its own choice, else the app default.
    static func resolved(for slug: String) -> AgentProvider { PetLibrary.preferredProvider(for: slug) ?? current }

    /// Whether it can put a question to the app part-way through a turn. The
    /// others are told what they may do when they start, and that is final.
    var asksHere: Bool { [.claude, .gemini, .opencode].contains(self) }

    var displayName: String {
        switch self {
        case .claude:  return "Claude"
        case .codex:   return "Codex"
        case .copilot: return "Copilot"
        case .cursor:  return "Cursor"
        case .gemini:  return "Gemini"
        case .opencode: return "OpenCode"
        }
    }

    var inputPlaceholder: String {
        "Ask \(displayName)..."
    }

    /// Brand accent color shown in the chat title bar icon badge.
    var brandColor: NSColor {
        switch self {
        case .claude:  return NSColor(red: 0.79, green: 0.38, blue: 0.26, alpha: 1.0)  // Anthropic terracotta
        case .codex:   return NSColor(red: 0.42, green: 0.41, blue: 0.95, alpha: 1.0)  // Codex purple-blue
        case .copilot: return NSColor(red: 0.0,  green: 0.47, blue: 0.84, alpha: 1.0)  // Microsoft Copilot blue
        case .cursor:  return NSColor(red: 0.20, green: 0.46, blue: 0.99, alpha: 1.0)  // Cursor blue
        case .gemini:  return NSColor(red: 0.55, green: 0.56, blue: 0.60, alpha: 1.0)  // Gemini gem silver
        case .opencode: return NSColor(red: 0.62, green: 0.60, blue: 0.58, alpha: 1.0)
        }
    }

    /// Asset catalog image name for the provider logo shown in the chat title bar.
    var logoImageName: String {
        switch self {
        case .claude:  return "logo-claude"
        case .codex:   return "logo-codex"
        case .copilot: return "logo-copilot"
        case .cursor:  return "logo-cursor"
        case .gemini:  return "logo-gemini"
        case .opencode: return "logo-opencode"  // Not in the catalog, so the symbol below is used.
        }
    }

    /// SF Symbol fallback if the logo asset is missing.
    var symbolName: String {
        switch self {
        case .claude:  return "sparkle"
        case .codex:   return "terminal"
        case .copilot: return "infinity"
        case .cursor:  return "play.fill"
        case .gemini:  return "cube.fill"
        case .opencode: return "rectangle.portrait.inset.filled"
        }
    }

    /// Returns provider name styled per theme format.
    func titleString(format: TitleFormat) -> String {
        switch format {
        case .uppercase:      return displayName.uppercased()
        case .lowercaseTilde: return "\(displayName.lowercased()) ~"
        case .capitalized:    return displayName
        }
    }

    var installInstructions: String {
        switch self {
        case .claude:
            return "To install, run this in Terminal:\n  curl -fsSL https://claude.ai/install.sh | sh\n\nOr download from https://claude.ai/download"
        case .codex:
            return "To install, run this in Terminal:\n  npm install -g @openai/codex"
        case .copilot:
            return "To install, run this in Terminal:\n  npm install -g @github/copilot"
        case .cursor:
            return "To install Cursor Agent, run this in Terminal:\n  curl https://cursor.com/install -fsS | bash\n\nThen add ~/.local/bin to your PATH if prompted."
        case .gemini:
            return "Gemini runs in Google's Antigravity CLI. To install it, run this in Terminal:\n  \(installCommand)"
        case .opencode:
            return "To install, run this in Terminal:\n  \(installCommand)"
        }
    }

    /// One line to paste into Terminal.
    var installCommand: String {
        switch self {
        case .claude:  return "curl -fsSL https://claude.ai/install.sh | bash"
        case .codex:   return "npm install -g @openai/codex"
        case .copilot: return "npm install -g @github/copilot"
        case .cursor:  return "curl https://cursor.com/install -fsS | bash"
        case .gemini:  return "curl -fsSL https://antigravity.google/cli/install.sh | bash"
        case .opencode: return "curl -fsSL https://opencode.ai/install | bash"
        }
    }

    func createSession() -> AgentSession {
        switch self {
        case .claude:  return ClaudeSession()
        case .codex:   return CodexSession()
        case .copilot: return CopilotSession()
        case .cursor:  return CursorSession()
        case .gemini, .opencode: return ACPSession(self)
        }
    }

    /// Models known to be valid without querying the CLI. Used as picker
    /// suggestions for providers that don't expose a headless model list.
    /// (Claude's aliases are stable/documented; others fetch or use Custom.)
    var knownModels: [String] {
        switch self {
        case .claude: return ["opus", "sonnet", "haiku"]
        default:      return []
        }
    }

    /// Executable names this provider will try, in order. Gemini falls back
    /// to the legacy `gemini` binary when Antigravity's `agy` isn't present.
    var binaryCandidates: [String] {
        switch self {
        case .claude:  return ["claude"]
        case .codex:   return ["codex"]
        case .copilot: return ["copilot"]
        case .cursor:  return ["cursor-agent"]
        case .gemini:  return ["agy", "gemini"]
        case .opencode: return ["opencode"]
        }
    }

    /// What to tell the user when this CLI reports they aren't signed in.
    var signInHint: String {
        switch self {
        case .claude:  return "Open Terminal and run:\n  claude\nthen use /login."
        case .codex:   return "Open Terminal and run:\n  codex login"
        case .copilot: return "Open Terminal and run:\n  copilot\nthen use /login."
        case .cursor:  return "Open Terminal and run:\n  cursor-agent login"
        case .gemini:  return "Open Terminal and run:\n  agy login"
        case .opencode: return "Open Terminal and run:\n  opencode auth login"
        }
    }

    /// Friendly, actionable replacement for a raw CLI auth error.
    var notSignedInMessage: String {
        "Not signed in to \(displayName).\n\n\(signInHint)\n\nThen come back and chat here."
    }
}

// MARK: - Authentication failures

/// Substrings that mean "the user isn't signed in to this CLI".
///
/// Centralised because every CLI words this differently *and* rewords it
/// between releases. Cursor moved from "not logged in" to "Authentication
/// required", which silently turned its friendly sign-in hint into dead code —
/// the pet showed a raw stderr dump instead. Codex, Copilot and Gemini had no
/// detection at all. One list, checked by `scripts/check-agents.py`.
let authFailureMarkers: [String] = [
    "not logged in",
    "not signed in",
    "not authenticated",
    "login required",
    "authentication required",
    "unauthenticated",
    "unauthorized",
    "please run /login",
    "please log in",
    "please sign in",
    "sign in to continue",
    "no credentials",
    "invalid api key",
    "missing api key",
]

/// Log lines that explain nothing. Codex writes "Reading additional input from
/// stdin..." on every single run.
let benignStderrMarkers: [String] = [
    "reading additional input from stdin",
    "reading prompt from stdin",
]

/// The log without its chatter, or nil when nothing else is in it.
func meaningfulStderr(_ text: String) -> String? {
    let kept = text
        .split(whereSeparator: \.isNewline)
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { line in
            guard !line.isEmpty else { return false }
            let low = line.lowercased()
            return !benignStderrMarkers.contains { low.contains($0) }
        }
    return kept.isEmpty ? nil : kept.joined(separator: "\n")
}

/// True when CLI output looks like a sign-in problem rather than a real error.
func looksLikeAuthFailure(_ text: String) -> Bool {
    let lower = text.lowercased()
    return authFailureMarkers.contains { lower.contains($0) }
}

// MARK: - Model listing (best-effort)

/// Run a CLI and pull single-token model ids from its stdout. Times out so a
/// CLI that drops into an interactive prompt can't hang the picker.
func captureModelList(binaryPath: String, arguments: [String],
                      environment: [String: String],
                      completion: @escaping ([String]) -> Void) {
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: binaryPath)
    proc.arguments = arguments
    proc.environment = environment
    let out = Pipe()
    // Give the CLI a closed stdin rather than inheriting the app's. Model
    // listing runs without any "print/headless" flag, so a CLI that sees an
    // interactive stdin may try to draw a TUI — Ink-based ones fail loudly
    // with "Raw mode is not supported on the current process.stdin" and spray
    // terminal escape codes into our output. The timeout below is the backstop;
    // this is the actual prevention.
    proc.standardInput = FileHandle.nullDevice
    proc.standardOutput = out
    proc.standardError = Pipe()

    var finished = false
    let finish: ([String]) -> Void = { models in
        if finished { return }
        finished = true
        DispatchQueue.main.async { completion(models) }
    }

    proc.terminationHandler = { _ in
        let data = out.fileHandleForReading.readDataToEndOfFile()
        let text = String(data: data, encoding: .utf8) ?? ""
        finish(parseModelTokens(text))
    }
    do {
        try proc.run()
    } catch {
        finish([])
        return
    }
    DispatchQueue.global().asyncAfter(deadline: .now() + 5) {
        if proc.isRunning { proc.terminate() }
    }
}

/// Keep only single-token, model-id-looking lines (skips headers/tables).
func parseModelTokens(_ text: String) -> [String] {
    var seen = Set<String>()
    var result: [String] = []
    for raw in text.split(separator: "\n") {
        // Some print a name for people after a tab.
        let line = (raw.split(separator: "\t").first ?? "").trimmingCharacters(in: .whitespaces)
        guard !line.contains(" "),
              line.range(of: "^[A-Za-z][A-Za-z0-9._:/-]{1,}$", options: .regularExpression) != nil
        else { continue }
        if seen.insert(line).inserted { result.append(line) }
    }
    return result
}

// MARK: - Title Format

enum TitleFormat {
    case uppercase       // "CLAUDE"
    case lowercaseTilde  // "claude ~"
    case capitalized     // "Claude"
}

// MARK: - Message

struct AgentMessage: Codable {
    enum Role: String, Codable { case user, assistant, error, toolUse, toolResult }
    let role: Role
    let text: String
}

// MARK: - Usage formatting

/// What a turn used, exactly as the CLI reported it. Anything the CLI did not
/// say stays nil: the app never estimates a number.
struct TurnUsage: Equatable, Codable {
    var inputTokens: Int?
    var outputTokens: Int?
    var costUSD: Double?

    /// Nil when there is nothing to report.
    static func reported(inputTokens: Int?, outputTokens: Int?, costUSD: Double?) -> TurnUsage? {
        guard inputTokens != nil || outputTokens != nil || (costUSD ?? 0) > 0 else { return nil }
        return TurnUsage(inputTokens: inputTokens, outputTokens: outputTokens, costUSD: costUSD)
    }

    static func + (new: TurnUsage, old: TurnUsage?) -> TurnUsage {
        guard let old else { return new }
        func sum<N: AdditiveArithmetic>(_ a: N?, _ b: N?) -> N? { a.map { $0 + (b ?? .zero) } ?? b }
        return TurnUsage(inputTokens: sum(new.inputTokens, old.inputTokens), outputTokens: sum(new.outputTokens, old.outputTokens),
                         costUSD: sum(new.costUSD, old.costUSD))
    }

    var tokens: Int? {
        inputTokens == nil && outputTokens == nil ? nil : (inputTokens ?? 0) + (outputTokens ?? 0)
    }

    var note: String? {
        formatUsageNote(inputTokens: inputTokens, outputTokens: outputTokens, costUSD: costUSD)
    }

    /// 840, 2.1k, 34k, 1.2M
    static func compact(_ n: Int) -> String {
        switch n {
        case ..<1_000:     return "\(n)"
        case ..<10_000:    return String(format: "%.1fk", Double(n) / 1_000).replacingOccurrences(of: ".0k", with: "k")
        case ..<1_000_000: return "\(n / 1_000)k"
        default:           return String(format: "%.1fM", Double(n) / 1_000_000)
        }
    }

    static func money(_ usd: Double) -> String {
        usd < 0.01 ? "<$0.01" : String(format: "$%.2f", usd)
    }
}

/// Build a compact "↑in ↓out tok · $cost" line from whatever a provider reports.
/// Returns nil when there's nothing useful to show.
func formatUsageNote(inputTokens: Int?, outputTokens: Int?, costUSD: Double?) -> String? {
    var parts: [String] = []
    if let i = inputTokens, let o = outputTokens {
        parts.append("↑\(i) ↓\(o) tok")
    } else if let o = outputTokens {
        parts.append("↓\(o) tok")
    } else if let i = inputTokens {
        parts.append("↑\(i) tok")
    }
    if let c = costUSD, c > 0 {
        parts.append(String(format: "$%.4f", c))
    }
    guard !parts.isEmpty else { return nil }
    return "  " + parts.joined(separator: " · ")
}

// MARK: - Access

/// How much a pet's agent may do without asking.
///
/// The app used to start every CLI with its "skip all permissions" flag, in
/// the user's home folder. That is not something to hand to a stranger, so
/// asking first is now the default and full access is a choice made per pet.
enum AgentAccess: String, CaseIterable, Codable {
    case ask, edits, full

    var title: String {
        switch self {
        case .ask:   return "Ask first"
        case .edits: return "Edit files"
        case .full:  return "Full access"
        }
    }

    /// For an agent that can't ask, "Ask first" has to mean "look but don't
    /// touch", and the setting says so.
    func explanation(for provider: AgentProvider) -> String {
        switch (self, provider.asksHere) {
        case (.ask, true):    return "Asks you in the notch before it changes or runs anything."
        case (.ask, false):   return "Can read and answer, but not change files. \(provider.displayName) can't ask from here."
        case (.edits, true):  return "Edits files in its folder freely. Asks before running commands."
        case (.edits, false): return "Can edit files in its folder."
        case (.full, _):      return "Runs anything without asking. Use only where that is safe."
        }
    }
}

/// An agent asking whether it may go ahead.
/// Names of tools, in words.
enum ToolName {
    /// "mcp__github__create_issue" is "github: create issue".
    static func plain(_ tool: String) -> String {
        let parts = tool.components(separatedBy: "__")
        guard isFromServer(tool), parts.count > 2 else { return tool }
        // Claude's own connectors are called "claude_ai_Gmail".
        let server = parts[1].replacingOccurrences(of: "^claude_ai_", with: "", options: .regularExpression)
        return "\(server.replacingOccurrences(of: "_", with: " ")): \(spaced(parts[2...].joined(separator: "_")))"
    }

    /// Tools from an MCP server can do anything, whatever they are called.
    static func isFromServer(_ tool: String) -> Bool { tool.hasPrefix("mcp__") }

    /// "dangerouslyDisableSandbox" and "owner_id", as people write them.
    static func spaced(_ name: String) -> String {
        name.replacingOccurrences(of: "([a-z0-9])([A-Z])", with: "$1_$2", options: .regularExpression)
            .split(separator: "_").map { $0.dropFirst().contains(where: \.isUppercase) ? String($0) : $0.lowercased() }
            .joined(separator: " ")
    }
}

struct PermissionRequest: Identifiable {
    struct Question: Equatable {
        struct Option: Equatable { let label: String; let detail: String }
        let text: String
        let options: [Option]
        let allowsSeveral: Bool
    }
    enum Kind: Equatable {
        case tool
        case plan(String)
        case questions([Question])
    }

    struct Detail: Equatable {
        let name, value: String
        var isLong: Bool { value.utf8.count > 80 || value.contains(where: \.isNewline) }
    }

    let id: String
    let provider: AgentProvider
    let tool: String
    /// The exact command, place or address, and everything else that was sent
    /// along with it. Never shortened here: people should be able to read all of
    /// what they are agreeing to.
    let detail: String
    let others: [Detail]
    /// What it is good for, in the agent's own words.
    let purpose: String?
    /// What it would do to files, as far as it has said so.
    let changes: [FileChange]
    let kind: Kind
    let input: [String: Any]
    /// Rules Claude offers to remember, passed back untouched.
    let suggestions: [[String: Any]]
    /// What "Allow in this chat" would go on allowing, in a few words. Nil if
    /// that is not on offer.
    let chatRule: String?

    /// The answer in Claude's own words.
    func reply(_ decision: PermissionDecision) -> [String: Any] {
        switch decision {
        case .allow:
            return ["behavior": "allow", "updatedInput": input]
        case .allowForChat:
            // Keep the CLI's own suggestion, but only for this chat. Nothing is
            // written to the user's settings.
            let rules = suggestions.map { $0.merging(["destination": "session"]) { _, new in new } }
            return ["behavior": "allow", "updatedInput": input].merging(rules.isEmpty ? [:] : ["updatedPermissions": rules]) { a, _ in a }
        case .answer(let answers):
            return ["behavior": "allow", "updatedInput": input.merging(["answers": answers]) { _, new in new }]
        case .deny:
            return ["behavior": "deny", "message": "The user said no."]
        }
    }

    init(id: String, provider: AgentProvider, tool: String, input: [String: Any],
         suggestions: [[String: Any]] = [], chatRule: String? = nil, changes: [FileChange]? = nil) {
        self.id = id
        self.provider = provider
        self.tool = tool
        self.input = input
        self.suggestions = suggestions
        self.chatRule = chatRule ?? Self.words(for: suggestions)
        self.changes = (changes ?? FileChange.read(tool: tool, input: input)).filter { !$0.lines.isEmpty }
        purpose = tool == "Bash" ? input["description"] as? String : nil
        let main = ["command", "file_path", "notebook_path", "path", "url", "query", "pattern"].first { (input[$0] as? String)?.isEmpty == false }
        detail = main.flatMap { input[$0] as? String } ?? ""
        let rest = input.keys.sorted().compactMap { key -> Detail? in
            if key == main || tool == "Bash" && ["description", "timeout"].contains(key) { return nil }
            return Self.words(for: input[key]).map { Detail(name: ToolName.spaced(key), value: $0) }
        }
        // A long text would push everything else out of sight.
        others = rest.filter { !$0.isLong } + rest.filter(\.isLong)
        if tool == "ExitPlanMode", let plan = input["plan"] as? String {
            kind = .plan(plan)
        } else if tool == "AskUserQuestion", let raw = input["questions"] as? [[String: Any]], !raw.isEmpty {
            kind = .questions(raw.map { q in
                Question(text: q["question"] as? String ?? "",
                         options: (q["options"] as? [[String: Any]] ?? []).map {
                             .init(label: $0["label"] as? String ?? "", detail: $0["description"] as? String ?? "")
                         },
                         allowsSeveral: q["multiSelect"] as? Bool ?? false)
            })
        } else {
            kind = .tool
        }
    }

    /// What it wants to do. Only says what is certain for this very tool: one
    /// called "create_refund" doesn't add a file.
    var wish: String {
        let files = Set(changes.map(\.path)).count
        switch tool {
        case "Bash":                                return "run a command"
        case "Delete":                              return "delete a file"
        case "Move":                                return "move a file"
        case _ where files > 1:                     return "change \(files) files"
        case _ where files == 1:                    return changes.allSatisfy(\.isNew) ? "add a file" : "change a file"
        case "Edit", "MultiEdit", "Write", "NotebookEdit": return "change a file"
        case "Read":                                return "read a file"
        case "Glob", "Grep", "LS", "Search":        return "look through files"
        case "WebFetch":                            return "open a web page"
        case "WebSearch":                           return "search the web"
        case "Agent", "Task":                       return "call in a helper"
        default:                                    return "use \(ToolName.plain(tool))"
        }
    }

    private static func words(for value: Any?) -> String? {
        switch value {
        case nil, is NSNull:      return nil
        case let text as String:  return text.isEmpty ? "(empty)" : text
        case let n as NSNumber:   return CFGetTypeID(n) == CFBooleanGetTypeID() ? (n.boolValue ? "yes" : "no") : n.stringValue
        case let other?:
            guard JSONSerialization.isValidJSONObject(other) else { return "\(other)" }
            func json(_ options: JSONSerialization.WritingOptions) -> String {
                (try? JSONSerialization.data(withJSONObject: other, options: options)).map { String(decoding: $0, as: UTF8.self) } ?? "\(other)"
            }
            let short = json([.sortedKeys, .withoutEscapingSlashes])
            return short.count < 90 ? short : json([.sortedKeys, .withoutEscapingSlashes, .prettyPrinted])
        }
    }

    /// Claude's rules look like "Bash" with "npm test:*".
    private static func words(for suggestions: [[String: Any]]) -> String? {
        let parts = suggestions.flatMap { one -> [String] in
            switch one["type"] as? String {
            case "addRules"?, "replaceRules"?:
                return (one["rules"] as? [[String: Any]] ?? []).map { rule in
                    let tool = rule["toolName"] as? String ?? "this tool"
                    guard let content = rule["ruleContent"] as? String, !content.isEmpty else { return "any use of \(ToolName.plain(tool))" }
                    return content.hasSuffix(":*") ? content.dropLast(2) + " …" : content
                }
            case "setMode"?:
                return [one["mode"] as? String == "acceptEdits" ? "all changes to files" : "\(one["mode"] as? String ?? "another") mode"]
            case "addDirectories"?:
                return (one["directories"] as? [String] ?? []).map { "files in \(($0 as NSString).lastPathComponent)" }
            default:
                return []
            }
        }
        return suggestions.isEmpty ? nil : parts.isEmpty ? "what Claude suggests" : parts.joined(separator: ", ")
    }
}

enum PermissionDecision {
    case allow
    /// Allow this and whatever rule the CLI suggested, until the chat ends.
    case allowForChat
    case deny
    /// Answers to `Kind.questions`, keyed by the question's text.
    case answer([String: String])
}

// MARK: - Session

/// One conversation with an agent, through its command line tool. What all of
/// them share is here: finding the tool, running it, and telling the pet how it
/// goes. A subclass knows what its own tool wants to hear and what it says.
class AgentSession {
    let provider: AgentProvider
    init(_ provider: AgentProvider) { self.provider = provider }

    // The tool takes these when it starts, so set them before `start()`.
    /// Where it works. Nil is the user's home folder.
    var workingDirectory: URL?
    /// Nil is the agent's own choice.
    var model: String?
    var access: AgentAccess = .ask

    var history: [AgentMessage] = []
    /// It can be sent a message.
    var isRunning = false
    /// It is working on one.
    var isBusy = false

    var onText: ((String) -> Void)?
    var onError: ((String) -> Void)?
    var onToolUse: ((String, [String: Any]) -> Void)?
    var onToolResult: ((String, Bool) -> Void)?
    var onSessionReady: (() -> Void)?
    var onTurnComplete: (() -> Void)?
    var onProcessExit: (() -> Void)?
    /// What the turn used, if the agent says so.
    var onUsage: ((TurnUsage) -> Void)?
    /// The slash commands the agent knows.
    var onProviderCommands: (([String]) -> Void)?
    /// The agent waits for an answer.
    var onPermission: ((PermissionRequest) -> Void)?
    /// It stopped waiting, so the question should disappear.
    var onPermissionWithdrawn: ((String) -> Void)?

    /// The agent's own name for this conversation, to go on with it later.
    /// Without one it knows nothing of what was said.
    var resumeId: String? { didSet { if resumeId == nil { spent = 0 } } }
    /// What the conversation has cost so far, as far as that is known.
    var spent: Double? = 0
    /// It holds something that would be lost if it left, such as what you
    /// allowed for this chat.
    var staysOn = false
    /// It no longer has the conversation, and is about to begin a new one.
    private var startsOver = false

    var process: AgentProcess?
    var path = ""
    private var log: [String] = []
    private var isEnded = false

    var folder: URL { workingDirectory ?? FileManager.default.homeDirectoryForCurrentUser }

    // MARK: What the pet asks of it

    func start() {
        ShellEnvironment.resolve { [weak self] _ in
            // Never at once, or it could fail before the message is on its way.
            DispatchQueue.main.async {
                guard let self, !self.isEnded else { return }
                guard let path = ShellEnvironment.find(self.provider.binaryCandidates) else {
                    self.fail("\(self.provider.displayName) was not found on this Mac.\n\n\(self.provider.installInstructions)")
                    self.onProcessExit?()
                    return
                }
                self.path = path
                self.found()
            }
        }
    }

    func send(message: String, attachments: [ChatAttachment] = []) {}

    /// Stop the turn, and keep the conversation.
    func interrupt() {
        guard isBusy else { return }
        isBusy = false
        process?.stop()
        process = nil
    }

    func terminate() {
        isEnded = true
        isRunning = false
        isBusy = false
        process?.stop()
        process = nil
    }

    func answer(_ request: PermissionRequest, _ decision: PermissionDecision) {}

    /// The models to choose from, as far as the agent can say.
    func listModels(completion: @escaping ([String]) -> Void) { completion([]) }

    // MARK: What a subclass fills in

    /// The tool was found.
    func found() {
        isRunning = true
        onSessionReady?()
    }

    func parseLine(_ line: String) {}

    /// The tool has exited, though most stay for the next message.
    func ended(_ status: Int32) {
        if isBusy, let lastWords { fail(lastWords) }
        guard !startsOver else { return }
        isRunning = false
        isBusy = false
        onProcessExit?()
    }

    /// Ask the last question again, of an agent that starts afresh.
    func again() {}

    /// Whether it can leave until the next message. It would come back knowing
    /// what was said, but not with what it left running.
    var mayLeave: Bool {
        guard let process else { return false }
        return !isBusy && !staysOn && process.isQuiet && !process.leftSomethingRunning
    }

    // MARK: What a subclass uses

    /// What was said before, for an agent that has no memory of it: it lost the
    /// conversation, or works in another folder now.
    var recap: String {
        guard resumeId == nil else { return "" }
        var said: [String] = [], room = 12_000
        for message in history.dropLast().reversed() where message.role == .user || message.role == .assistant {
            let line = (message.role == .user ? "Me: " : "You: ") + message.text
            room -= line.count
            guard room > 0 else { break }
            said.insert(line, at: 0)
        }
        return said.isEmpty ? "" : "For your memory, this is what we said before:\n\n\(said.joined(separator: "\n\n"))\n\nMy message now:\n\n"
    }

    /// Agents report what the whole conversation has cost. This is what the
    /// last message added to it.
    func added(to total: Double?) -> Double? {
        guard let total else { return nil }
        defer { spent = total }
        return spent.flatMap { total > $0 ? total - $0 : nil }
    }

    /// Starts the tool. If it won't start, the pet says why.
    @discardableResult
    func launch(_ arguments: [String], environment: [String: String] = [:], takesInput: Bool = false) -> Bool {
        let new = AgentProcess(path, arguments, in: folder, environment: ShellEnvironment.processEnvironment().merging(environment) { $1 },
                               takesInput: takesInput)
        process?.forget()
        (log, startsOver) = ([], false)
        new.onLine = { [weak self] in self?.parseLine($0) }
        new.onLog = { [weak self] line in
            self?.log.append(String(line.prefix(300)))
            if let extra = self?.log.count, extra > 8 { self?.log.removeFirst() }
        }
        new.onEnd = { [weak self] status in
            guard let self else { return }
            self.process = nil
            self.ended(status)
            guard self.startsOver else { return }
            self.startsOver = false
            self.again()
        }
        do { try new.start() } catch {
            (isRunning, isBusy) = (false, false)
            let isGone = !FileManager.default.fileExists(atPath: folder.path)
            fail(isGone ? "The folder \(folder.path) is gone. Give this pet another one in Settings."
                        : "\(provider.displayName) could not be started: \(error.localizedDescription)")
            // The next message tries again from the beginning.
            onProcessExit?()
            return false
        }
        process = new
        return true
    }

    /// What it logged last, in case it ended without saying why.
    var lastWords: String? { meaningfulStderr(log.joined(separator: "\n")) }

    /// It went wrong. Only for what the agent calls a failure: a reply that
    /// merely mentions signing in is not a sign-in problem.
    func fail(_ text: String) {
        guard !startsOver else { return }
        if resumeId != nil, isBusy, Self.meansForgotten(text) {
            (resumeId, startsOver) = (nil, true)
            return
        }
        let text = looksLikeAuthFailure(text) ? provider.notSignedInMessage
            : Self.isAboutModel(text) ? "\(provider.displayName) can't use \(model ?? "the model it chose"). Choose another one in this pet's settings, or update \(provider.displayName).\n\n\(text)"
            : text
        history.append(AgentMessage(role: .error, text: text))
        onError?(text)
    }

    func finish() {
        guard isBusy, !startsOver else { return }
        isBusy = false
        onTurnComplete?()
    }

    /// "The requested model is not supported", "model: claude-x not found"
    static func isAboutModel(_ text: String) -> Bool {
        text.range(of: "\\bmodel\\b.{0,60}\\b(not (supported|found|available|exist)|doesn't exist|unavailable)\\b", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// "No conversation found with session ID", "no rollout found for thread id"
    static func meansForgotten(_ text: String) -> Bool {
        let thing = "(conversation|session|chat|thread|rollout)"
        return text.range(of: "\\b(no|unknown|invalid)\\b( saved)? \(thing)\\b|\\b\(thing)\\b.{0,80}\\b(not found|not exist|doesn't exist|expired)\\b",
                          options: [.regularExpression, .caseInsensitive]) != nil
    }
}

/// An agent whose tool answers one message and then exits.
class OneShotSession: AgentSession {
    /// The last message, with what was attached to it.
    private var question = ""

    func arguments(for message: String) -> [String] { [message] }

    /// These only take words, so a text file goes along in full, and a picture
    /// by its name.
    override func send(message: String, attachments: [ChatAttachment] = []) {
        guard isRunning, !isBusy else { return }
        isBusy = true
        history.append(AgentMessage(role: .user, text: message))
        let files = attachments.map { file -> String in
            if case .text(let content) = file.kind { return "[\(file.filename)]\n\(content)\n\n" }
            return "[Image: \(file.filename)]\n"
        }
        question = files.joined() + message
        again()
    }

    override func again() { if isBusy { launch(arguments(for: recap + question)) } }

    /// The tool warns about all sorts of things in its log, so that only counts
    /// when there was no answer.
    override func ended(_ status: Int32) {
        guard isBusy else { return }
        let last = history.last?.role
        if last != .error, status != 0 || last == .user {
            fail(lastWords ?? "\(provider.displayName) stopped without an answer.")
        }
        finish()
    }
}

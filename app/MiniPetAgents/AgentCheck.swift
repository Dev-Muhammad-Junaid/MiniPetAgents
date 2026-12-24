import Foundation
import Observation

/// Runs a short command and returns what it printed. Always finishes: a
/// command that hangs is stopped after `timeout`.
enum Subprocess {
    struct Result { let status: Int32; let output: String }

    static func run(_ path: String, _ arguments: [String], timeout: TimeInterval = 8,
                    environment: [String: String] = ShellEnvironment.processEnvironment()) async -> Result? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: path)
                p.arguments = arguments
                p.environment = environment
                p.currentDirectoryURL = FileManager.default.temporaryDirectory
                p.standardInput = FileHandle.nullDevice
                let pipe = Pipe()
                p.standardOutput = pipe
                p.standardError = pipe
                do { try p.run() } catch { return continuation.resume(returning: nil) }
                let stop = DispatchWorkItem { p.terminate() }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: stop)
                // Read before waiting: a full pipe would otherwise block the
                // command, and the wait would never end.
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                stop.cancel()
                continuation.resume(returning: Result(status: p.terminationStatus,
                                                      output: String(decoding: data, as: UTF8.self)))
            }
        }
    }
}

/// Which agent CLIs this Mac has, and whether they are signed in. Everything
/// comes from asking each CLI; no credential is ever read.
@Observable
final class AgentCheck {
    static let shared = AgentCheck()

    enum State: Equatable {
        case checking
        case missing
        /// `signedIn` is nil when the CLI has no way to say.
        case found(version: String, signedIn: Bool?)

        var isUsable: Bool {
            if case .found(_, let signedIn) = self { return signedIn != false }
            return false
        }
    }

    private(set) var states: [AgentProvider: State] = [:]

    func state(_ p: AgentProvider) -> State { states[p] ?? .checking }

    func run() {
        for provider in AgentProvider.selectableCases {
            if states[provider] == nil { states[provider] = .checking }
            Task { @MainActor in self.states[provider] = await Self.look(for: provider) }
        }
    }

    static func look(for provider: AgentProvider) async -> State {
        guard let path = await find(provider) else { return .missing }
        let raw = await Subprocess.run(path, ["--version"])?.output ?? ""
        return .found(version: version(in: raw), signedIn: await signedIn(provider, path))
    }

    @MainActor
    private static func find(_ provider: AgentProvider) async -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for name in provider.binaryCandidates {
            let places = ["\(home)/.local/bin/\(name)", "/opt/homebrew/bin/\(name)", "/usr/local/bin/\(name)"]
            let found = await withCheckedContinuation { c in
                ShellEnvironment.findBinary(name: name, fallbackPaths: places) { c.resume(returning: $0) }
            }
            if let found { return found }
        }
        return nil
    }

    /// The first thing that looks like a version: "2.1.355 (Claude Code)",
    /// "codex-cli 0.180.0", "2026.08.04-abc".
    static func version(in text: String) -> String {
        guard let r = text.range(of: #"\d+\.\d+[\w.\-]*"#, options: .regularExpression) else { return "" }
        return String(text[r]).trimmingCharacters(in: CharacterSet(charactersIn: ".-"))
    }

    private static func signedIn(_ provider: AgentProvider, _ path: String) async -> Bool? {
        switch provider {
        case .claude:
            guard let r = await Subprocess.run(path, ["auth", "status"]) else { return nil }
            return reads(r.output, yes: "\"loggedIn\": true", no: "\"loggedIn\": false") ?? (r.status == 0)
        case .codex:
            return await Subprocess.run(path, ["login", "status"]).map { $0.status == 0 }
        case .cursor:
            guard let r = await Subprocess.run(path, ["status"]) else { return nil }
            return reads(r.output, yes: "logged in as", no: "not logged in")
        case .gemini:
            return await Subprocess.run(path, ["login", "--status"]).map { $0.status == 0 }
        case .copilot:
            // Copilot offers no way to ask without starting a session.
            return nil
        }
    }

    static func reads(_ text: String, yes: String, no: String) -> Bool? {
        if text.localizedCaseInsensitiveContains(no) { return false }
        if text.localizedCaseInsensitiveContains(yes) { return true }
        return nil
    }
}

import Foundation

class ShellEnvironment {
    private static var cachedEnvironment: [String: String]?
    private static var waiting: [([String: String]?) -> Void] = []

    /// The environment of the user's own login shell, which is where version
    /// managers and custom install folders are set up. Asked for once and kept.
    /// Call on the main thread.
    static func resolve(completion: @escaping ([String: String]?) -> Void) {
        if let cached = cachedEnvironment { return completion(cached) }
        waiting.append(completion)
        // One shell is enough, however many pets are asking.
        guard waiting.count == 1 else { return }
        Task { @MainActor in
            // Entries end in a zero byte, since a value may contain new lines.
            // A profile that waits for input is given up on after ten seconds.
            let result = await Subprocess.run("/bin/zsh", ["-l", "-i", "-c", "printf '\\0[[env\\0'; /usr/bin/env -0; printf 'env]]\\0'"],
                                              timeout: 10, environment: ProcessInfo.processInfo.environment)
            cachedEnvironment = result.flatMap { parse($0.output) }
            let callers = waiting
            waiting = []
            callers.forEach { $0(cachedEnvironment) }
        }
    }

    /// Reads what is between the markers, ignoring anything a profile printed.
    static func parse(_ output: String) -> [String: String]? {
        guard let start = output.range(of: "\0[[env\0"),
              let end = output.range(of: "env]]\0", range: start.upperBound..<output.endIndex) else { return nil }
        var found: [String: String] = [:]
        for entry in output[start.upperBound..<end.lowerBound].split(separator: "\0") {
            guard let equals = entry.firstIndex(of: "=") else { continue }
            found[String(entry[..<equals])] = String(entry[entry.index(after: equals)...])
        }
        return found.isEmpty ? nil : found
    }

    /// Where a command line tool is, or nil. Looks wherever the user's own shell
    /// would, and in the usual places. Call it after `resolve`.
    static func find(_ names: [String]) -> String? {
        let folders = (processEnvironment()["PATH"] ?? "").split(separator: ":")
        for name in names {
            for folder in folders where FileManager.default.isExecutableFile(atPath: "\(folder)/\(name)") { return "\(folder)/\(name)" }
        }
        return nil
    }

    /// The user's own environment, with the usual places for tools at the end of
    /// the path, so that their order counts first.
    static func processEnvironment() -> [String: String] {
        var env = cachedEnvironment ?? ProcessInfo.processInfo.environment
        var path = (env["PATH"] ?? "/usr/bin:/bin").split(separator: ":").map(String.init)
        let usual = [".local/bin", ".npm-global/bin", ".opencode/bin"].map { NSHomeDirectory() + "/" + $0 } + ["/opt/homebrew/bin", "/usr/local/bin"]
        path += usual.filter { !path.contains($0) }
        env["PATH"] = path.joined(separator: ":")
        env["TERM"] = "dumb"
        env["MINIPETAGENTS"] = "1"  // Tells the Claude Code plugin to stay quiet.
        return env
    }
}

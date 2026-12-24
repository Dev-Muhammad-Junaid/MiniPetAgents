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

    /// Find a binary by name using the shell PATH + fallback locations.
    static func findBinary(name: String, fallbackPaths: [String], completion: @escaping (String?) -> Void) {
        resolve { env in
            // Check shell PATH first
            if let shellPath = env?["PATH"] {
                for dir in shellPath.components(separatedBy: ":") {
                    let candidate = "\(dir)/\(name)"
                    if FileManager.default.isExecutableFile(atPath: candidate) {
                        completion(candidate)
                        return
                    }
                }
            }

            // Fallback locations
            for fallback in fallbackPaths {
                if FileManager.default.isExecutableFile(atPath: fallback) {
                    completion(fallback)
                    return
                }
            }

            completion(nil)
        }
    }

    /// Build a process environment dict with essential PATH entries included.
    static func processEnvironment(extraPaths: [String] = []) -> [String: String] {
        var env = cachedEnvironment ?? ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let essentialPaths = [
            "\(home)/.local/bin",
            "\(home)/.local/share/claude/versions",
            "/usr/local/bin",
            "/opt/homebrew/bin"
        ] + extraPaths
        let currentPath = env["PATH"] ?? "/usr/bin:/bin"
        let missingPaths = essentialPaths.filter { !currentPath.contains($0) }
        if !missingPaths.isEmpty {
            env["PATH"] = (missingPaths + [currentPath]).joined(separator: ":")
        }
        env["TERM"] = "dumb"
        env["MINIPETAGENTS"] = "1"  // Tells the Claude Code plugin to stay quiet.
        return env
    }

}

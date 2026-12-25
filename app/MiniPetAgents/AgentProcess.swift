import Foundation

/// Cuts what arrives into lines. It works on bytes, so a character that comes
/// in two halves is never damaged.
final class LineCutter {
    private var rest = Data()

    func add(_ new: Data) -> [String] {
        guard let last = new.lastIndex(of: 0x0A) else { rest.append(new); return [] }
        let whole = rest + new[...last]
        rest = Data(new[new.index(after: last)...])
        return whole.split(separator: 0x0A).map { String(decoding: $0, as: UTF8.self) }
    }

    /// The last line may have no end.
    func finish() -> String? {
        defer { rest = Data() }
        return rest.isEmpty ? nil : String(decoding: rest, as: UTF8.self)
    }
}

/// One run of an agent's command line tool. What it says arrives line by line,
/// on the main thread.
final class AgentProcess {
    var onLine: ((String) -> Void)?
    /// What it writes to its log. Mostly chatter, and no sign that it failed.
    var onLog: ((String) -> Void)?
    /// It has ended, and its last line has been delivered.
    var onEnd: ((Int32) -> Void)?
    /// The checks keep a record of what is said, to explain what went wrong.
    static var onAnything: ((AgentProcess, String) -> Void)?

    private let process = Process()
    private let input = Pipe(), output = Pipe(), log = Pipe()
    private let writing = DispatchQueue(label: "agent.input")
    private var open = 2, hasExited = false, isOver = false
    private var lastHeard = Date(), helpers: Set<pid_t>?

    init(_ path: String, _ arguments: [String], in folder: URL, environment: [String: String], takesInput: Bool = false) {
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.currentDirectoryURL = folder
        process.environment = environment
        // A tool that inherits the app's input believes it sits in a terminal,
        // and fails when it tries to draw there.
        process.standardInput = takesInput ? input : FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = log
    }

    deinit { if process.isRunning { process.terminate() } }

    func start() throws {
        process.terminationHandler = { [weak self] _ in DispatchQueue.main.async { self?.exited() } }
        read(output) { $0.onLine }
        read(log) { $0.onLog }
        do { try process.run() } catch { close(); throw error }
    }

    /// One JSON object per line. Written in the background, since a long
    /// message would keep the app waiting until the agent has read it.
    func write(_ object: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: object, options: .withoutEscapingSlashes) else { return }
        Self.onAnything?(self, "> " + String(decoding: data, as: UTF8.self))
        data.append(0x0A)
        let file = input.fileHandleForWriting
        writing.async { try? file.write(contentsOf: data) }
    }

    /// Tells it that nothing more will come.
    func closeInput() {
        let file = input.fileHandleForWriting
        writing.async { try? file.close() }
    }

    /// Ends it. Nothing more is heard from it.
    func stop() {
        guard !isOver else { return }
        close()
        guard process.isRunning else { return }
        process.terminate()
        // One that ignores this would carry on working unseen.
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { [process] in
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }

    /// Lets it finish by itself, for example because it is still saving the chat.
    /// Nothing more is heard from it. It keeps itself alive until then.
    func forget() {
        (onLine, onLog) = (nil, nil)
        onEnd = { _ in withExtendedLifetime(self) {} }
    }

    // MARK: Is it still at work?

    /// It has said nothing for a minute.
    var isQuiet: Bool { Date().timeIntervalSince(lastHeard) > 60 }

    /// Remember the helpers it starts with, such as its MCP servers.
    func noteHelpers() { if helpers == nil { helpers = children } }

    /// Something it started later still runs, such as a server it was asked for.
    var leftSomethingRunning: Bool { !children.isSubset(of: helpers ?? []) }

    private var children: Set<pid_t> {
        var list = [pid_t](repeating: 0, count: 512)
        proc_listchildpids(process.processIdentifier, &list, Int32(list.count * MemoryLayout<pid_t>.size))
        return Set(list.filter { $0 > 0 })
    }

    private func read(_ pipe: Pipe, _ listener: @escaping (AgentProcess) -> ((String) -> Void)?) {
        let cutter = LineCutter()
        pipe.fileHandleForReading.readabilityHandler = { [weak self] file in
            let data = file.availableData, isEnd = data.isEmpty
            var lines = cutter.add(data)
            if isEnd {
                // Left in place, this is called again and again for as long as
                // the pipe exists, and keeps a whole processor core busy.
                file.readabilityHandler = nil
                if let last = cutter.finish() { lines.append(last) }
            }
            guard isEnd || !lines.isEmpty else { return }
            DispatchQueue.main.async {
                guard let self else { return }
                self.lastHeard = Date()
                for line in lines where !self.isOver {
                    Self.onAnything?(self, "< " + line)
                    listener(self)?(line)
                }
                guard isEnd else { return }
                self.open -= 1
                self.endIfDone()
            }
        }
    }

    private func exited() {
        hasExited = true
        endIfDone()
        // Something the tool started may still hold on to its output.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.end() }
    }

    private func endIfDone() { if hasExited, open == 0 { end() } }

    private func end() {
        guard !isOver else { return }
        close()
        let tell = onEnd
        onEnd = nil
        tell?(process.terminationStatus)
    }

    private func close() {
        isOver = true
        for pipe in [output, log] { pipe.fileHandleForReading.readabilityHandler = nil }
    }
}

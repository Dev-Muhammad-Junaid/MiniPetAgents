import Foundation

// MARK: - Session metadata

struct ChatSession {
    let id: String          // ISO8601 timestamp used as filename stem
    let date: Date
    let preview: String     // first user message, truncated
    let messageCount: Int
}

/// A chat as it is kept on this Mac.
struct SavedChat: Codable {
    var messages: [AgentMessage] = []
    /// The agent's own name for it, where it took place, and what it has cost.
    var agentId: String?
    var folder: String?
    var spent: Double?

    /// Before the agent's own name was kept, a file was only the messages.
    static func read(_ data: Data) -> SavedChat? {
        let decoder = JSONDecoder()
        return (try? decoder.decode(SavedChat.self, from: data))
            ?? (try? decoder.decode([AgentMessage].self, from: data)).map { SavedChat(messages: $0) }
    }
}

// MARK: - Store

enum HistoryStore {

    // ~/Library/Application Support/MiniPetAgents/history/<key>/<sessionId>.json
    private static func dir(for key: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask)[0]
        return base.appendingPathComponent("MiniPetAgents/history/\(sanitize(key))", isDirectory: true)
    }

    // MARK: Session IDs

    static func newSessionId() -> String {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime, .withDashSeparatorInDate,
                             .withColonSeparatorInTime]
        return fmt.string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
    }

    // MARK: Load / save

    static func load(key: String, sessionId: String) -> SavedChat {
        let url = dir(for: key).appendingPathComponent(sessionId + ".json")
        return (try? Data(contentsOf: url)).flatMap(SavedChat.read) ?? SavedChat()
    }

    static func save(key: String, sessionId: String, _ chat: SavedChat) {
        let folder = dir(for: key)
        guard let data = try? JSONEncoder().encode(chat) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: folder.appendingPathComponent(sessionId + ".json"), options: .atomic)
    }

    static func delete(key: String, sessionId: String) {
        let url = dir(for: key).appendingPathComponent(sessionId + ".json")
        try? FileManager.default.removeItem(at: url)
    }

    // MARK: List sessions (newest first)

    static func listSessions(key: String) -> [ChatSession] {
        let d = dir(for: key)
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: d, includingPropertiesForKeys: [.contentModificationDateKey],
            options: .skipsHiddenFiles)
        else { return [] }

        return files
            .filter { $0.pathExtension == "json" }
            .compactMap { url -> ChatSession? in
                let id = url.deletingPathExtension().lastPathComponent
                let attrs = try? url.resourceValues(forKeys: [.contentModificationDateKey])
                let date = attrs?.contentModificationDate ?? Date.distantPast
                guard let msgs = (try? Data(contentsOf: url)).flatMap(SavedChat.read)?.messages else { return nil }
                let preview = msgs.first(where: { $0.role == .user })?.text
                    .prefix(60).description ?? "Empty session"
                return ChatSession(id: id, date: date, preview: preview,
                                   messageCount: msgs.count)
            }
            .sorted { $0.date > $1.date }
    }

    // MARK: Helpers

    private static func sanitize(_ s: String) -> String {
        s.replacingOccurrences(of: "[^a-zA-Z0-9._-]", with: "_", options: .regularExpression)
    }
}

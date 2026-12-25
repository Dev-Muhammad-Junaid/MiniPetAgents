import Foundation

/// The playful word shown while a pet works.
///
/// Every word belongs to a kind of work, so the fun part is still true: a pet
/// that says "Burrowing" really is running a command. The line under the word
/// always gives the plain facts. These are our own words, not any vendor's.
enum StatusWords {
    enum Work: String, CaseIterable {
        case thinking, reading, searching, editing, running, web, planning, delegating

        var symbol: String {
            switch self {
            case .thinking:   return "ellipsis"
            case .reading:    return "doc.text"
            case .searching:  return "magnifyingglass"
            case .editing:    return "pencil"
            case .running:    return "terminal"
            case .web:        return "globe"
            case .planning:   return "list.bullet"
            case .delegating: return "person.2"
            }
        }
    }

    static let words: [Work: [String]] = [
        .thinking:   ["Pondering", "Mulling it over", "Puzzling", "Daydreaming", "Chewing on it", "Noodling"],
        .reading:    ["Sniffing around", "Nosing through", "Leafing through", "Peeking", "Snooping"],
        .searching:  ["Tracking", "Foraging", "Following a scent", "Rummaging", "Hunting"],
        .editing:    ["Tinkering", "Nest-building", "Whittling", "Stitching", "Grooming"],
        .running:    ["Burrowing", "Scampering", "Zooming", "Digging", "Spelunking"],
        .web:        ["Fetching", "Roaming", "Wandering afield", "Exploring"],
        .planning:   ["Plotting a route", "Circling the spot", "Mapping it out", "Scheming"],
        .delegating: ["Rallying the pack", "Calling in friends", "Herding"],
    ]

    /// Tool names differ between CLIs, so match on what they have in common.
    static func work(forTool tool: String?) -> Work {
        guard let name = tool?.lowercased(), !name.isEmpty else { return .thinking }
        if ToolName.isFromServer(name) { return .web }
        func has(_ parts: String...) -> Bool { parts.contains { name.contains($0) } }
        if has("web", "fetch", "browser", "url") { return .web }
        if has("task", "agent", "delegate") { return .delegating }
        if has("todo", "plan") { return .planning }
        if has("grep", "glob", "search", "find", "list", "ls") { return .searching }
        if has("edit", "write", "patch", "filechange", "file_change", "create", "replace", "delete", "move") { return .editing }
        if has("bash", "shell", "command", "exec", "terminal", "run") { return .running }
        if has("read", "view", "open", "cat") { return .reading }
        return .thinking
    }

    /// The same turn and kind of work always give the same word, so it does
    /// not flicker between redraws, and it changes when the work changes.
    static func word(for work: Work, seed: UUID) -> String { pick(words[work] ?? [], seed) }

    /// One that fits beside the notch, where there is room for about ten letters.
    static func shortWord(for work: Work, seed: UUID) -> String {
        pick((words[work] ?? []).filter { $0.count <= 10 }, seed)
    }

    private static func pick(_ list: [String], _ seed: UUID) -> String {
        guard !list.isEmpty else { return "Working" }
        let n = seed.uuidString.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFFFF }
        return list[n % list.count]
    }
}

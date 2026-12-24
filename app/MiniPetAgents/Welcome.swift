import AppKit

/// First launch: find the coding agents already on this Mac and give each one a
/// pet, so there is someone in the notch the first time it opens.
enum Welcome {
    /// The pets drawn for this app, in the order they are handed out.
    static let starters = ["pip", "moss", "ember", "iris", "bolt"]
    private static let agents: [AgentProvider] = [.claude, .codex, .cursor, .copilot]

    static var folder: URL? { Bundle.main.url(forResource: "StarterPets", withExtension: nil) }

    /// The bundled copy, for a pet that is not installed.
    static func folder(of slug: String) -> URL? {
        starters.contains(slug) ? folder?.appendingPathComponent(slug) : nil
    }

    static var missing: [String] {
        starters.filter { PetLibrary.shared.pet(slug: $0) == nil }
    }

    /// Copies them next to any other petdex pets. A pet that is already there
    /// under the same name is left alone: it may be someone's own.
    static func install(_ slugs: [String]) {
        guard let folder else { return }
        let files = FileManager.default, root = PetLibrary.rootURL
        try? files.createDirectory(at: root, withIntermediateDirectories: true)
        for slug in slugs where !files.fileExists(atPath: root.appendingPathComponent(slug).path) {
            try? files.copyItem(at: folder.appendingPathComponent(slug), to: root.appendingPathComponent(slug))
        }
        PetLibrary.shared.rescan()
    }

    /// Who gets whom. With no agent installed yet there is still one pet, to
    /// say what is missing.
    static func pairs(for found: Set<AgentProvider>) -> [(slug: String, provider: AgentProvider)] {
        let here = agents.filter(found.contains)
        return Array(zip(starters, here.isEmpty ? [.claude] : here))
    }

    static func begin(on notch: NotchCommandCentre?) {
        Task { @MainActor in
            let found = await withTaskGroup(of: AgentProvider?.self) { group in
                for agent in agents {
                    group.addTask { if case .found = await AgentCheck.look(for: agent) { return agent } else { return nil } }
                }
                return await group.reduce(into: Set<AgentProvider>()) { if let agent = $1 { $0.insert(agent) } }
            }
            let pairs = pairs(for: found)
            install(pairs.map(\.slug))
            if let first = pairs.first { AgentProvider.current = first.provider }
            pairs.forEach { PetLibrary.setPreferredProvider($0.provider, for: $0.slug) }
            notch?.model.greeting = greeting(for: pairs, found: found)
            notch?.open(pet: pairs.first?.slug, mode: .pets)
        }
    }

    static func greeting(for pairs: [(slug: String, provider: AgentProvider)], found: Set<AgentProvider>) -> NotchModel.Greeting {
        let names = pairs.map { PetLibrary.shared.pet(slug: $0.slug)?.displayName ?? $0.slug.capitalized }
        guard !found.isEmpty else {
            return .init(title: "Say hello to \(names[0])",
                         text: "No coding agent was found on this Mac yet. Add one, and \(names[0]) gets to work.", hasAgents: false)
        }
        return .init(title: "Say hello to \(names.formatted(.list(type: .and)))",
                     text: pairs.count == 1 ? "\(names[0]) runs \(pairs[0].provider.displayName), which was already on this Mac."
                        : "One for each agent already on this Mac: \(pairs.map(\.provider.displayName).formatted(.list(type: .and))).",
                     hasAgents: true)
    }
}

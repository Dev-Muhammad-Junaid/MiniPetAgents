import AppKit

/// First launch: find the coding agents already on this Mac and give each one a
/// pet, so there is someone in the notch the first time it opens. And once, later:
/// our pets introduce themselves to someone who has others.
enum Welcome {
    /// The pets drawn for this app, in the order they are handed out.
    static let starters = ["pip", "moss", "ember", "iris", "bolt"]
    private static let agents: [AgentProvider] = [.claude, .codex, .cursor, .copilot]
    private static let introducedKey = "welcome.introducedOurs"

    static var folder: URL? { Bundle.main.url(forResource: "StarterPets", withExtension: nil) }

    /// The bundled copy, for a pet that is not installed.
    static func folder(of slug: String) -> URL? {
        starters.contains(slug) ? folder?.appendingPathComponent(slug) : nil
    }

    static var missing: [String] {
        starters.filter { PetLibrary.shared.pet(slug: $0) == nil }
    }

    static func install(_ slugs: [String]) {
        for slug in slugs { if let folder = folder(of: slug) { try? PetLibrary.add(folder, as: slug) } }
        PetLibrary.shared.rescan()
    }

    /// What Pip, Moss and the others say about themselves.
    static func about(_ slug: String) -> (name: String, line: String) {
        guard let folder = folder(of: slug), let data = try? Data(contentsOf: folder.appendingPathComponent("pet.json")),
              let info = try? PetMetadata.decode(from: data, slug: slug) else { return (slug.capitalized, "") }
        return (info.displayName, info.about ?? "")
    }

    /// Who gets whom. With no agent installed yet there is still one pet, to
    /// say what is missing.
    static func pairs(for found: Set<AgentProvider>, among slugs: [String] = starters) -> [(slug: String, provider: AgentProvider)] {
        let here = agents.filter(found.contains)
        return Array(zip(slugs, here.isEmpty ? [.claude] : here))
    }

    @MainActor private static func agentsHere() async -> Set<AgentProvider> {
        await withTaskGroup(of: AgentProvider?.self) { group in
            for agent in agents {
                group.addTask { if case .found = await AgentCheck.look(for: agent) { return agent } else { return nil } }
            }
            return await group.reduce(into: Set<AgentProvider>()) { if let agent = $1 { $0.insert(agent) } }
        }
    }

    /// One agent each, as far as they go round. What you have chosen stays.
    private static func hand(_ pairs: [(slug: String, provider: AgentProvider)]) {
        for pair in pairs where PetLibrary.preferredProvider(for: pair.slug) == nil {
            PetLibrary.setPreferredProvider(pair.provider, for: pair.slug)
        }
    }

    // MARK: - The first launch

    /// Pets you have from petdex already get the agents. Without any, ours move in.
    static func begin(on notch: NotchCommandCentre?) {
        Task { @MainActor in
            let found = await agentsHere(), own = PetLibrary.shared.pets.map(\.slug)
            let pairs = pairs(for: found, among: own.isEmpty ? starters : own)
            if own.isEmpty { install(pairs.map(\.slug)) }
            if !AgentProvider.isChosen, let first = pairs.first { AgentProvider.current = first.provider }
            hand(pairs)
            notch?.model.greeting = greeting(for: pairs, found: found, own: own.count)
            notch?.open(pet: pairs.first?.slug, mode: .pets)
        }
    }

    static func greeting(for pairs: [(slug: String, provider: AgentProvider)], found: Set<AgentProvider>, own: Int = 0) -> NotchModel.Greeting {
        let names = pairs.map { PetLibrary.shared.pet(slug: $0.slug)?.displayName ?? $0.slug.capitalized }
        let runs = pairs.map(\.provider.displayName).formatted(.list(type: .and))
        let title = own == 0 ? "Say hello to \(names.formatted(.list(type: .and)))"
            : own == 1 ? "\(names[0]) lives here now" : "Your pets live here now"
        let text = found.isEmpty ? "No coding agent was found on this Mac yet. Add one, and \(own > 1 ? "they get" : "\(names[0]) gets") to work."
            : own > 1 ? "They run \(runs), which \(pairs.count == 1 ? "was" : "were") already on this Mac."
            : pairs.count == 1 ? "\(names[0]) runs \(runs), which was already on this Mac."
            : "One for each agent already on this Mac: \(runs)."
        return .init(kind: found.isEmpty ? .noAgent : .hello, title: title, text: text)
    }

    // MARK: - Later, for someone with other pets

    /// Someone who came with pets from petdex may not know that there are ours. The
    /// notch does not open for this. It waits there until it is answered, once.
    static func introduction(to pets: [String] = PetLibrary.shared.pets.map(\.slug),
                             isAnswered: Bool = UserDefaults.standard.bool(forKey: introducedKey)) -> NotchModel.Greeting? {
        guard !isAnswered, !pets.isEmpty, !starters.contains(where: pets.contains) else { return nil }
        return .init(kind: .newPets, title: "Five new pets", text: "They breathe, blink and watch your pointer.")
    }

    static func introduced() { UserDefaults.standard.set(true, forKey: introducedKey) }

    /// All of ours that are missing. Their agents follow when they are found.
    static func moveIn(_ done: @escaping ([String]) -> Void) {
        let new = missing
        install(new)
        Task { @MainActor in
            hand(pairs(for: await agentsHere(), among: new))
            done(new)
        }
    }
}

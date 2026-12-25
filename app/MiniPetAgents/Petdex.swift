import AppKit
import ImageIO

/// One pet on petdex.dev, a public gallery of pets made by other people.
struct PetdexPet: Identifiable, Equatable {
    let slug: String
    let name: String
    let maker: String?
    let sheet: URL
    let info: URL
    /// The name as it is compared in a search: no capitals, no accents.
    let plainName: String

    var id: String { slug }
    /// What the sprites are called before the pet is added. The slug alone could
    /// belong to a pet that is already here.
    var preview: String { Petdex.previewPrefix + slug }

    init?(_ entry: [String: Any]) {
        guard let slug = entry["slug"] as? String, Petdex.isSafe(slug),
              let sheet = Petdex.address(entry["spritesheetUrl"]), ["webp", "png"].contains(sheet.pathExtension.lowercased()),
              let info = Petdex.address(entry["petJsonUrl"]) else { return nil }
        self.slug = slug
        self.sheet = sheet
        self.info = info
        let given = (entry["displayName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        name = given.isEmpty ? slug : given
        let by = (entry["submittedBy"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        maker = by.isEmpty ? nil : by
        plainName = Petdex.plain(name)
    }
}

/// Finds and fetches pets from petdex.dev.
///
/// The list is one file, asked for the first time somebody searches. A pet is
/// two more: a description and a picture. They come from strangers, so both are
/// checked before they get near the other pets, and nothing is ever run.
@Observable
final class Petdex {
    static let shared = Petdex()
    static let previewPrefix = "petdex:"
    static let list = URL(string: "https://petdex.dev/api/manifest")!

    enum Stage { case idle, asking, ready, failed }
    private(set) var stage = Stage.idle
    private(set) var pets: [PetdexPet] = []

    @ObservationIgnored private var asking: Task<[PetdexPet]?, Never>?
    @ObservationIgnored private var fetching: [String: Task<URL, Error>] = [:]
    @ObservationIgnored private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 20
        c.httpMaximumConnectionsPerHost = 5
        c.httpAdditionalHeaders = ["User-Agent": "MiniPetAgents", "Referer": "https://petdex.dev/"]
        return URLSession(configuration: c)
    }()

    enum Problem: LocalizedError {
        case unreachable, damaged
        // Short enough for one line on a card.
        var errorDescription: String? { self == .damaged ? "Arrived damaged" : "Couldn’t be fetched" }
    }

    // MARK: The list

    /// Asks for the list once, however many searches are waiting for it. After a
    /// failure it can be asked for again.
    @MainActor
    func ask() async {
        guard stage != .ready else { return }
        let session = session
        let task = asking ?? Task.detached(priority: .userInitiated) {
            guard let (data, reply) = try? await session.data(from: Petdex.list), Petdex.isFine(reply, data.count, most: 20_000_000) else { return nil }
            return Petdex.pets(from: data)
        }
        asking = task
        stage = .asking
        let found = await task.value
        // Whoever comes back first has done the rest.
        guard asking == task else { return }
        asking = nil
        pets = found ?? []
        stage = pets.isEmpty ? .failed : .ready
    }

    /// Entries that are not a pet, or that point anywhere but petdex's own files,
    /// are left out.
    static func pets(from data: Data) -> [PetdexPet]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = root["pets"] as? [[String: Any]] else { return nil }
        return entries.compactMap(PetdexPet.init)
    }

    /// Best first: the name itself, names that begin with it, a word in the name
    /// that does, and then anything that has every word somewhere.
    static func search(_ text: String, in pets: [PetdexPet]) -> [PetdexPet] {
        let wanted = plain(text), words = wanted.split(separator: " ")
        guard !words.isEmpty else { return [] }
        let ranked = pets.compactMap { pet -> (pet: PetdexPet, rank: Int)? in
            let name = pet.plainName
            if name == wanted || pet.slug == wanted { return (pet, 0) }
            if name.hasPrefix(wanted) { return (pet, 1) }
            if name.contains(" " + wanted) { return (pet, 2) }
            return words.allSatisfy { name.contains($0) || pet.slug.contains($0) } ? (pet, 3) : nil
        }
        return ranked.sorted { ($0.rank, $0.pet.plainName, $0.pet.slug) < ($1.rank, $1.pet.plainName, $1.pet.slug) }.map(\.pet)
    }

    static func plain(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: One pet

    /// Both files of a pet, checked, in a temporary folder of their own.
    @MainActor
    func fetch(_ pet: PetdexPet) async throws -> URL {
        if let already = fetching[pet.slug] { return try await already.value }
        let session = session
        let task = Task.detached(priority: .userInitiated) { () throws -> URL in
            let files = FileManager.default, folder = Petdex.previews.appendingPathComponent(pet.slug, isDirectory: true)
            if Petdex.isPet(folder) { return folder }
            let fresh = Petdex.previews.appendingPathComponent("." + UUID().uuidString, isDirectory: true)
            try files.createDirectory(at: fresh, withIntermediateDirectories: true)
            defer { try? files.removeItem(at: fresh) }
            for (address, name, most) in [(pet.info, "pet.json", 256_000), (pet.sheet, "spritesheet." + pet.sheet.pathExtension.lowercased(), 16_000_000)] {
                guard let (data, reply) = try? await session.data(from: address), Petdex.isFine(reply, data.count, most: most) else { throw Problem.unreachable }
                try data.write(to: fresh.appendingPathComponent(name))
            }
            guard Petdex.isPet(fresh) else { throw Problem.damaged }
            try? files.removeItem(at: folder)
            try files.moveItem(at: fresh, to: folder)
            return folder
        }
        fetching[pet.slug] = task
        do { return try await task.value } catch {
            fetching[pet.slug] = nil
            throw error
        }
    }

    /// Fetched pets are only there to look at. Those that were added have been
    /// copied by then.
    @MainActor
    func forgetPreviews() {
        fetching.values.forEach { $0.cancel() }
        fetching = [:]
        try? FileManager.default.removeItem(at: Self.previews)
        SpriteCache.shared.forgetPreviews()
    }

    static let previews = FileManager.default.temporaryDirectory
        .appendingPathComponent("MiniPetAgents-petdex-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)

    /// Where the pictures of a pet that has not been added yet are.
    static func folder(ofPreview name: String) -> URL? {
        name.hasPrefix(previewPrefix) ? previews.appendingPathComponent(String(name.dropFirst(previewPrefix.count)), isDirectory: true) : nil
    }

    // MARK: Checks

    /// A slug becomes the name of a folder, so it can hold nothing that leads
    /// out of it or hides it.
    static func isSafe(_ slug: String) -> Bool {
        !slug.isEmpty && slug.count <= 100 && !slug.hasPrefix(".")
            && slug.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }
    }

    static func address(_ value: Any?) -> URL? {
        guard let text = value as? String, let url = URL(string: text), url.scheme == "https", url.host() == "assets.petdex.dev" else { return nil }
        return url
    }

    private static func isFine(_ reply: URLResponse, _ size: Int, most: Int) -> Bool {
        guard let reply = reply as? HTTPURLResponse, let host = reply.url?.host() else { return false }
        return reply.statusCode == 200 && size > 0 && size <= most && (host == "petdex.dev" || host.hasSuffix(".petdex.dev"))
    }

    /// Whether a folder holds a pet that can be shown: a description that can be
    /// read, and a picture of a sensible size with a resting row in it.
    static func isPet(_ folder: URL) -> Bool {
        guard let sheet = PetPack.sheetURL(in: folder), let source = CGImageSourceCreateWithURL(sheet as CFURL, nil),
              let about = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = about[kCGImagePropertyPixelWidth] as? Int, let h = about[kCGImagePropertyPixelHeight] as? Int,
              w >= 64, h >= 64, w <= 8192, h <= 8192 else { return false }
        return PetPack.rows([.idle], from: folder)[.idle] != nil
    }
}

import AppKit
import SwiftUI

// MARK: - Headless self-test

/// Exercises each provider through the app's own `AgentSession` implementation
/// — process launch, argv, streaming, output parsing, turn completion — rather
/// than through the CLI directly.
///
/// `scripts/check-agents.py` proves the CLIs accept our arguments. It cannot
/// prove we understand what they send back: a provider can rename an event or
/// reshape its JSON and still accept every flag, leaving a pet that sits in the
/// thinking pose forever. This closes that gap.
///
///     "/Applications/Mini Pet Agents.app/Contents/MacOS/Mini Pet Agents" \
///         --self-test-agents [--only claude,codex]
enum AgentSelfTest {
    private static let marker = "PETOK"

    enum Outcome {
        case pass(String)
        case auth
        case fail(String)
        case skipped(String)
    }

    static func run(only: [String]?, timeout: TimeInterval) -> Never {
        let providers = AgentProvider.allCases.filter {
            only == nil || only!.contains($0.rawValue)
        }
        // An app bundle's stdout is fully buffered, so a batched report at the
        // end arrives as nothing at all if anything goes sideways. Unbuffer and
        // emit each provider the moment it resolves — this doubles as progress
        // for a run that can take several minutes.
        setvbuf(stdout, nil, _IONBF, 0)

        var anyFailed = false
        say("")
        for provider in providers {
            let outcome = exercise(provider, timeout: timeout)
            let (mark, detail): (String, String)
            switch outcome {
            case .pass(let d):    (mark, detail) = ("ok  ", d)
            case .auth:           (mark, detail) = ("auth", "not signed in — app showed the sign-in prompt")
            case .skipped(let d): (mark, detail) = ("skip", d)
            case .fail(let d):
                (mark, detail) = ("FAIL", d)
                anyFailed = true
            }
            say("  \(mark)  \(provider.rawValue.padding(toLength: 10, withPad: " ", startingAt: 0)) \(detail)")
        }

        cleanUp()
        say("")
        say(anyFailed
            ? "A provider failed inside the app's own session layer."
            : "Every provider completed a turn through the app's session layer.")
        fflush(stdout)
        exit(anyFailed ? 1 : 0)
    }

    /// stdout for the report, mirrored to stderr so the result survives even if
    /// the caller only captured one of them.
    private static func say(_ line: String) {
        print(line)
        fflush(stdout)
    }

    /// Asks it to remember a word, starts it again and asks for the word, as after
    /// the app was closed. Then once more with a name it doesn't know, as when it
    /// has thrown the chat away. (Copilot never says so, and charges by message.)
    private static func exercise(_ provider: AgentProvider, timeout: TimeInterval) -> Outcome {
        guard installedBinary(for: provider) != nil else {
            return .skipped("\(provider.binaryCandidates.joined(separator: "/")) not installed")
        }

        var history: [AgentMessage] = [], name: String?
        /// Nil when the word came back.
        func ask(_ message: String, as id: String?) -> Outcome? {
            let session = AgentSelfTest.session(provider)
            var streamed = "", failure: String?, finished = false
            session.onText = { streamed += $0 }
            session.onTurnComplete = { finished = true }
            session.onError = { failure = failure ?? $0; finished = true }
            session.onProcessExit = { finished = true }
            (session.history, session.resumeId) = (history, id)
            session.start()
            pump(until: { session.isRunning || finished }, deadline: Date().addingTimeInterval(15))
            session.send(message: message)
            pump(until: { finished }, deadline: Date().addingTimeInterval(timeout))
            (history, name) = (session.history, session.resumeId)
            session.terminate()
            if let failure { return looksLikeAuthFailure(failure) ? .auth : .fail(oneLine(failure)) }
            if !finished { return .fail("no turn-complete within \(Int(timeout))s") }
            return streamed.contains(marker) ? nil : .fail("the reply was: \(oneLine(streamed))")
        }

        if let problem = ask("Remember this word: \(marker). Reply with that word only.", as: nil) { return problem }
        let first = name, again = "Which word was it? Reply with that word only."
        if case .fail(let why)? = ask(again, as: first) { return .fail("does not remember after a restart: \(why)") }
        guard first != nil, name == first else { return .fail("did not go on with the same chat") }
        guard provider != .copilot else { return .pass("answers, and remembers after a restart") }
        if case .fail(let why)? = ask(again, as: UUID().uuidString.lowercased()) { return .fail("does not cope with a lost chat: \(why)") }
        return .pass("answers, remembers after a restart, and goes on with a chat it has lost")
    }

    /// Run the main loop until `condition` holds or we pass `deadline`. The
    /// session classes dispatch their callbacks to the main queue, so the loop
    /// has to actually turn for any of this to make progress.
    private static func pump(until condition: () -> Bool, deadline: Date) {
        while !condition(), Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
    }

    /// The checks give agents an empty folder, so that nobody's files are touched.
    private static let folder: URL = {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mpa-check-\(getpid())")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    fileprivate static func session(_ provider: AgentProvider) -> AgentSession {
        let session = provider.createSession()
        session.workingDirectory = folder
        return session
    }

    fileprivate static func cleanUp() { try? FileManager.default.removeItem(at: folder) }

    fileprivate static func installedBinary(for provider: AgentProvider) -> String? { ShellEnvironment.find(provider.binaryCandidates) }

    private static func oneLine(_ s: String) -> String {
        let flat = s.split(whereSeparator: \.isNewline).joined(separator: " ")
        return String(flat.prefix(110))
    }
}

// MARK: - Headless feature self-test

/// Everything about the app that can be checked without a window or a pointer:
/// sprite packs, the hit-test geometry, preference round-trips, and the string
/// matchers that decide what the user is shown when a CLI misbehaves.
///
///     "…/Mini Pet Agents" --self-test-features
enum FeatureSelfTest {
    /// Canonical petdex row lengths. The padding past these is blank.
    private static let canonical: [(PetState, Int)] = [
        (.idle, 6), (.runRight, 8), (.runLeft, 8), (.waving, 4), (.jumping, 5),
        (.failed, 8), (.waiting, 6), (.running, 6), (.review, 6),
    ]

    private static var failures = 0
    private static var checks = 0

    static func run() -> Never {
        setvbuf(stdout, nil, _IONBF, 0)
        print("")
        let before = Belongings()
        spritePacks()
        hitGeometry()
        walking()
        preferences()
        matchers()
        brokenPacks()
        petdex()
        missingBinaries()
        activityFeed()
        AdapterSelfTest.run(expect: expect, section: section)
        ACPSelfTest.run(expect: expect, section: section)
        SessionSelfTest.run(expect: expect, section: section)
        NotchSelfTest.run(expect: expect, section: section)
        section("your own things")
        let changed = before.changes(since: Belongings())
        expect(changed.isEmpty, "the checks leave your settings and chats as they were (changed: \(changed.joined(separator: ", ")))")
        before.putBack()
        print("")
        print(failures == 0
              ? "All \(checks) feature checks passed."
              : "\(failures) of \(checks) feature checks failed.")
        fflush(stdout)
        exit(failures == 0 ? 0 : 1)
    }

    /// What belongs to whoever runs this: the settings, and the names of the
    /// files in the app's folder. No check may change either.
    private struct Belongings {
        private let app = Bundle.main.bundleIdentifier ?? ""
        private let settings: [String: Any], files: Set<String>

        init() {
            settings = UserDefaults.standard.persistentDomain(forName: app) ?? [:]
            let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MiniPetAgents")
            files = Set((try? FileManager.default.subpathsOfDirectory(atPath: folder.path)) ?? [])
        }

        /// Without what Sparkle notes for itself. On a Mac where the app has never
        /// been opened, that can be in the middle of the checks.
        func changes(since later: Belongings) -> [String] {
            let keys = Set(settings.keys).union(later.settings.keys).filter { !$0.hasPrefix("SU") && settings[$0] as? NSObject != later.settings[$0] as? NSObject }
            return keys.sorted() + files.symmetricDifference(later.files).sorted()
        }

        func putBack() {
            if !changes(since: Belongings()).isEmpty { UserDefaults.standard.setPersistentDomain(settings, forName: app) }
        }
    }

    // MARK: checks

    private static func spritePacks() {
        section("sprite packs")
        let pets = PetLibrary.shared.pets
        guard !pets.isEmpty else { return skip("no pets installed") }

        for pet in pets {
            guard let pack = PetPack.load(from: pet.folderURL) else {
                fail("\(pet.slug): pack failed to load"); continue
            }
            for (state, expected) in canonical {
                guard let frames = pack.frames[state] else {
                    fail("\(pet.slug): missing \(state.rawValue)"); continue
                }
                expect(frames.count == expected, "\(pet.slug) \(state.rawValue): \(frames.count) frames, expected \(expected)")

                // The blank-frame bug: a padded cell inside the animation makes
                // the pet vanish for a beat at the end of every cycle.
                var blank: [Int] = []
                for (i, img) in frames.enumerated() {
                    var r = CGRect(origin: .zero, size: img.size)
                    guard let cg = img.cgImage(forProposedRect: &r, context: nil, hints: nil) else { continue }
                    if SpriteHitGeometry.isBlank(cg) { blank.append(i) }
                }
                expect(blank.isEmpty, blank.isEmpty
                       ? "\(pet.slug) \(state.rawValue): no blank frames"
                       : "\(pet.slug) \(state.rawValue): blank frame(s) at \(blank) — pet will blink out")
            }
        }
    }

    /// Pets once trod on the spot for three seconds, and crossed the display in one.
    private static func walking() {
        section("walking")
        let from = CGPoint(x: 100, y: 40), to = CGPoint(x: 400, y: 240), frame: CGFloat = 1.0 / 60
        var walk = Walk(from: from, to: to), last = from, steps: [CGFloat] = []
        while !walk.isOver, steps.count < 2000 {
            // Hurries for a while in the middle.
            walk.step(frame, pace: (120..<200).contains(steps.count) ? 120 : 60)
            steps.append(hypot(walk.place.x - last.x, walk.place.y - last.y))
            last = walk.place
        }
        expect(hypot(walk.place.x - to.x, walk.place.y - to.y) < 0.01, "a walk ends exactly where it was meant to")
        expect(steps.prefix(12).reduce(0, +) > 2, "it sets off at once")
        expect(steps.max() ?? 0 <= 120 * frame + 0.001, "nobody is faster than their legs")
        expect(zip(steps, steps.dropFirst()).allSatisfy { abs($0 - $1) < 0.12 }, "it never jumps, even when it starts or stops running")
        expect((150...420).contains(steps.count), "and it takes about as long as the way is far: \(steps.count) frames")
        walk = Walk(from: from, to: to)
        for _ in 0..<60 { walk.step(frame, pace: 60) }
        let here = walk.place
        walk.stop()
        walk.step(frame, pace: 60)
        expect(hypot(walk.place.x - here.x, walk.place.y - here.y) < 0.2, "held up, it carries on from where it stood")
        walk = Walk(from: from, to: from)
        expect(walk.isOver && walk.place == from, "a walk to where it already is, is over")

        let name = "mpa-selftest-dock", settings = UserDefaults(suiteName: name)
        settings?.removePersistentDomain(forName: name)
        settings?.set(Array(repeating: "app", count: 12), forKey: "persistent-apps")
        expect(PetAgentsController.dockWidth(from: settings) > 700, "a Dock nobody has resized is as wide as what is in it")
        settings?.set(96.0, forKey: "tilesize")
        expect(PetAgentsController.dockWidth(from: settings) > 1_400, "and a large one is wider")
        settings?.removePersistentDomain(forName: name)
        expect(PetAgentsController.dockWidth(from: settings) >= 240, "an empty one still has room for a pet")
    }

    private static func hitGeometry() {
        section("hit testing")
        guard let pet = PetLibrary.shared.pets.first,
              let pack = PetPack.load(from: pet.folderURL),
              let first = pack.frames[.idle]?.first else { return skip("no pet to sample") }
        var r = CGRect(origin: .zero, size: first.size)
        guard let cg = first.cgImage(forProposedRect: &r, context: nil, hints: nil) else {
            return fail("idle frame has no CGImage")
        }

        // A square window around a taller-than-wide frame letterboxes left and
        // right; those columns must not accept clicks.
        let box = CGSize(width: 96, height: 96)
        expect(SpriteHitGeometry.alpha(of: cg, atLayerPoint: CGPoint(x: 0.5, y: 48), layerSize: box) == 0,
               "left letterbox column should be transparent")
        expect(SpriteHitGeometry.alpha(of: cg, atLayerPoint: CGPoint(x: 95.5, y: 48), layerSize: box) == 0,
               "right letterbox column should be transparent")
        expect(SpriteHitGeometry.alpha(of: cg, atLayerPoint: CGPoint(x: -1, y: 48), layerSize: box) == 0,
               "points outside the layer should be transparent")

        // The sprite's own body must be hittable, or clicking a pet does nothing.
        var opaque = 0
        for y in stride(from: 4, to: 92, by: 4) {
            for x in stride(from: 4, to: 92, by: 4) {
                if SpriteHitGeometry.alpha(of: cg, atLayerPoint: CGPoint(x: CGFloat(x), y: CGFloat(y)),
                                           layerSize: box) > 30.0 / 255.0 { opaque += 1 }
            }
        }
        expect(opaque > 60, "sprite body should be broadly clickable (got \(opaque) opaque sample points)")

        // Orientation: a petdex sprite stands on the ground, so the bottom half
        // of the frame carries more ink than the very top. A vertical flip in
        // the mapping shows up here.
        func inkRow(_ y: CGFloat) -> Int {
            stride(from: 4, to: 92, by: 2).reduce(0) {
                $0 + (SpriteHitGeometry.alpha(of: cg, atLayerPoint: CGPoint(x: CGFloat($1), y: y),
                                              layerSize: box) > 0.1 ? 1 : 0)
            }
        }
        expect(inkRow(20) >= inkRow(92), "sprite should be denser near its feet than above its head (flip check)")
    }

    private static func preferences() {
        section("preferences")
        // Its own name for each run, so two at once do not disturb each other.
        let slug = "selftest-pet-\(ProcessInfo.processInfo.processIdentifier)"
        let before = PetLibrary.preferredPlacement(for: slug)

        for mode in PlacementMode.allCases {
            PetLibrary.setPreferredPlacement(mode, for: slug)
            expect(PetLibrary.preferredPlacement(for: slug) == mode,
                   "placement \(mode.rawValue) should round-trip")
            expect(!mode.displayName.isEmpty && !mode.symbolName.isEmpty,
                   "placement \(mode.rawValue) has a name and an icon for the pickers")
        }
        expect(PlacementMode.allCases.contains(.notch),
               "a pet can be placed in the notch instead of on the desktop")
        PetLibrary.setPreferredModel("some-model", for: slug)
        expect(PetLibrary.preferredModel(for: slug) == "some-model", "model should round-trip")
        PetLibrary.setPreferredModel(nil, for: slug)
        expect(PetLibrary.preferredModel(for: slug) == nil, "clearing the model should stick")
        PetLibrary.setPreferredProvider(.codex, for: slug)
        PetLibrary.shared.rescan()
        expect(PetLibrary.preferredProvider(for: slug) == .codex, "a pet whose folder is missing keeps its settings")
        PetLibrary.setPreferredProvider(nil, for: slug)

        // Removed option values linger in UserDefaults from older builds —
        // `alwaysWalk` was a real MovementMode until it was dropped. Resolving
        // one must fall back, not crash or return something unusable.
        UserDefaults.standard.set("alwaysWalk", forKey: "pet.\(slug).movementMode")
        let resolved = PetLibrary.resolvedMovementMode(for: slug)
        expect(MovementMode.allCases.contains(resolved),
               "a removed movementMode value should fall back to a valid mode (got \(resolved.rawValue))")
        UserDefaults.standard.set("ludicrous", forKey: "pet.\(slug).walkSpeed")
        expect(WalkSpeed.allCases.contains(PetLibrary.resolvedWalkSpeed(for: slug)),
               "an unknown walkSpeed should fall back to a valid speed")

        for suffix in ["placement", "model", "movementMode", "walkSpeed"] {
            UserDefaults.standard.removeObject(forKey: "pet.\(slug).\(suffix)")
        }
        PetLibrary.setPreferredPlacement(before, for: slug)
        UserDefaults.standard.removeObject(forKey: "pet.\(slug).placement")
    }

    private static func matchers() {
        section("error matchers")
        // The app's own sign-in message has to satisfy its own matcher, or a
        // signed-out provider shows a raw stderr dump instead of guidance.
        for provider in AgentProvider.allCases {
            expect(looksLikeAuthFailure(provider.notSignedInMessage),
                   "\(provider.rawValue): its own sign-in message should match the auth matcher")
        }
        // Real wording seen in the wild.
        for sample in ["Error: Authentication required. Please run 'agent login' first.",
                       "You are not logged in. Please run /login",
                       "401 Unauthorized"] {
            expect(looksLikeAuthFailure(sample), "should recognise: \(sample)")
        }
        expect(!looksLikeAuthFailure("file not found: config.toml"),
               "an ordinary error should not be read as a sign-in problem")

        expect(meaningfulStderr("Reading additional input from stdin...") == nil,
               "codex stdin chatter should be dropped entirely")
        expect(meaningfulStderr("Reading additional input from stdin...\nError: boom") == "Error: boom",
               "a real error alongside chatter should survive")
        expect(meaningfulStderr("   \n  \n") == nil, "whitespace-only stderr should be dropped")
        expect(meaningfulStderr("Error: boom") == "Error: boom", "a real error should pass through")
    }

    /// E-06 — a pack that is damaged on disk must be skipped, not crash the
    /// app or take the other pets down with it.
    private static func brokenPacks() {
        section("damaged pet packs")
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("mpa-selftest-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }

        func makeCase(_ name: String, json: String?, sheet: Bool) -> URL {
            let dir = root.appendingPathComponent(name)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            if let json = json {
                try? json.write(to: dir.appendingPathComponent("pet.json"),
                                atomically: true, encoding: .utf8)
            }
            if sheet {
                try? Data("not an image".utf8)
                    .write(to: dir.appendingPathComponent("spritesheet.png"))
            }
            return dir
        }

        expect(PetPack.load(from: makeCase("empty", json: nil, sheet: false)) == nil,
               "a directory with no pet.json is skipped")
        expect(PetPack.load(from: makeCase("badjson", json: "{ not json", sheet: true)) == nil,
               "malformed pet.json is skipped")
        expect(PetPack.load(from: makeCase("nosheet", json: "{\"id\":\"x\"}", sheet: false)) == nil,
               "a pack with no spritesheet is skipped")
        expect(PetPack.load(from: makeCase("badsheet", json: "{\"id\":\"x\"}", sheet: true)) == nil,
               "an undecodable spritesheet is skipped")
        for numbers in ["\"from\":5,\"to\":2", "\"row\":0,\"frames\":-1", "\"row\":0,\"frames\":999999999"] {
            expect(PetPack.load(from: makeCase("numbers", json: "{\"animations\":{\"idle\":{\(numbers)}}}", sheet: true)) == nil,
                   "impossible frame numbers are skipped: \(numbers)")
        }
        expect(PetState.allCases.allSatisfy { PetState.resolve($0.rawValue) == $0 }, "every movement is known by its own name")
        expect(PetPack.load(from: root.appendingPathComponent("does-not-exist")) == nil,
               "a missing directory is skipped")
    }

    /// Pets come from strangers, so what petdex sends is looked at twice: the
    /// list before it is shown, and the files before they join the others.
    private static func petdex() {
        section("pets from petdex")
        func entry(_ slug: String, _ name: String, on host: String = "assets.petdex.dev") -> [String: Any] {
            ["slug": slug, "displayName": name, "submittedBy": " Ana ", "spritesheetUrl": "https://\(host)/pets/x/sprite.webp",
             "petJsonUrl": "https://\(host)/pets/x/petjson.json"]
        }
        let list: [String: Any] = ["pets": [
            entry("cat-1", "Cat"), entry("catalog", "Catalog Foot"), entry("bobcat", "Bobcat"), entry("big-cat", "Big Cat"), entry("pinata", "Piñata"),
            entry("../evil", "Evil"), entry("..", "Evil"), entry(".hidden", "Hidden"), entry("a/b", "Path"), entry("elsewhere", "Elsewhere", on: "example.com"),
            ["slug": "half", "displayName": "Half"]]]
        let pets = (try? JSONSerialization.data(withJSONObject: list)).flatMap(Petdex.pets) ?? []
        expect(pets.map(\.slug) == ["cat-1", "catalog", "bobcat", "big-cat", "pinata"], "only whole entries with a safe name, from petdex's own files")
        expect(pets.first?.maker == "Ana", "and who shared it")
        expect(Petdex.pets(from: Data("<html>".utf8)) == nil, "an error page is not a list")
        expect(Petdex.search("cat", in: pets).map(\.slug) == ["cat-1", "catalog", "big-cat", "bobcat"], "the best match comes first")
        expect(Petdex.search("PINATA", in: pets).map(\.slug) == ["pinata"], "capitals and accents make no difference")
        expect(Petdex.search("cat big", in: pets).map(\.slug) == ["big-cat"], "words are found in any order")
        expect(Petdex.search("  ", in: pets).isEmpty, "a blank search finds nothing")

        let files = FileManager.default, room = files.temporaryDirectory.appendingPathComponent("mpa-petdex-\(UUID().uuidString)")
        defer { try? files.removeItem(at: room) }
        /// Eight cells across, and in each row a colour of its own.
        func pet(_ name: String, rows: Int, info: String = "{}", cut: Bool = false) -> URL {
            let folder = room.appendingPathComponent(name), sheet = folder.appendingPathComponent("spritesheet.png")
            try? files.createDirectory(at: folder, withIntermediateDirectories: true)
            try? Data(info.utf8).write(to: folder.appendingPathComponent("pet.json"))
            guard let c = CGContext(data: nil, width: 8 * 192, height: rows * 208, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return folder }
            for row in 0..<rows {
                c.setFillColor(CGColor(srgbRed: CGFloat(row) / 16, green: 0, blue: 0, alpha: 1))
                c.fill(CGRect(x: 0, y: (rows - 1 - row) * 208, width: 8 * 192, height: 208))
            }
            if let image = c.makeImage(), let out = CGImageDestinationCreateWithURL(sheet as CFURL, "public.png" as CFString, 1, nil) {
                CGImageDestinationAddImage(out, image, nil)
                CGImageDestinationFinalize(out)
            }
            if cut, let whole = try? Data(contentsOf: sheet) { try? whole.prefix(60).write(to: sheet) }
            return folder
        }
        /// The row a movement was cut from, told by its colour.
        func row(_ state: PetState, of folder: URL) -> Int? {
            guard let cell = PetPack.rows([state], from: folder)[state]?.frames.first, cell.height == 208 else { return nil }
            return NSBitmapImageRep(cgImage: cell).colorAt(x: 96, y: 104).map { Int(($0.redComponent * 16).rounded()) }
        }
        expect(row(.running, of: pet("nine", rows: 9)) == 7, "a sheet of nine rows is cut into nine")
        expect(row(.running, of: pet("eleven", rows: 11, info: "{\"spriteVersionNumber\":2}")) == 7, "a taller one into eleven")
        expect(row(.running, of: pet("silent", rows: 11)) == 7, "even if its file doesn't say it is taller")
        expect(Petdex.isPet(pet("whole", rows: 9)), "a whole pet is accepted")
        expect(!Petdex.isPet(pet("cut", rows: 9, cut: true)), "a picture that stopped halfway is not")
        expect(!Petdex.isPet(pet("words", rows: 9, info: "<html>")), "nor is a description that can't be read")
        expect(!Petdex.isPet(room.appendingPathComponent("nobody")), "nor is nothing at all")

        let home = room.appendingPathComponent("home"), first = pet("first", rows: 9, info: "{\"name\":\"First\"}"), second = pet("second", rows: 9, info: "{\"name\":\"Second\"}")
        try? PetLibrary.add(first, as: "same", to: home)
        try? PetLibrary.add(second, as: "same", to: home)
        let kept = try? String(contentsOf: home.appendingPathComponent("same/pet.json"), encoding: .utf8)
        expect(kept?.contains("First") == true, "adding a pet never replaces one with the same name")
        expect((try? files.contentsOfDirectory(atPath: home.path)) == ["same"], "and leaves nothing half done behind")
    }

    /// E-02 — when a CLI isn't installed the user needs to be told which one
    /// and how to get it, not handed a launch failure.
    private static func missingBinaries() {
        section("missing CLI guidance")
        for provider in AgentProvider.allCases {
            let text = provider.installInstructions
            expect(!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   "\(provider.rawValue): has install instructions")
            let mentionsBinary = provider.binaryCandidates.contains { text.contains($0) }
            expect(mentionsBinary || text.contains("http"),
                   "\(provider.rawValue): instructions name the binary or link somewhere")
        }
    }

    /// The Activity feed is only worth having if it never invents anything,
    /// so these pin the honesty rules as much as the mechanics.
    private static func activityFeed() {
        section("activity feed")
        // The store is the user's real history. The checks run against an
        // isolated, unsaved feed so nothing here can reach the file on disk.
        ActivityStore.shared.isolated { runActivityChecks(ActivityStore.shared) }
    }

    private static func runActivityChecks(_ store: ActivityStore) {
        store.clear()

        let a = store.beginTurn(petSlug: "pet-a", provider: .claude)
        expect(store.records.first?.id == a, "a new turn lands at the top of the feed")
        expect(store.records.first?.state == .live, "a new turn starts live")
        expect(store.live.count == 1, "it counts as live")
        expect(store.records.first?.activity == "Thinking",
               "a turn with no tool activity says Thinking, not an invented description")

        store.noteTool("Bash", detail: "npm test", for: a)
        expect(store.records.first?.activity == "Bash · npm test",
               "activity reads back the CLI's own tool and target")
        store.noteTool("Read", detail: nil, for: a)
        expect(store.records.first?.activity == "Read", "a tool with no detail shows just the tool")
        expect(store.records.first?.toolCalls == 2, "tool calls are counted")

        store.noteUsage("2.1k tokens · $0.04", for: a)
        expect(store.records.first?.usageNote == "2.1k tokens · $0.04",
               "the provider's usage line is stored verbatim, not re-derived")

        store.complete(a)
        expect(store.records.first?.state == .done, "completing moves the turn to done")
        expect(store.records.first?.endedAt != nil, "completing stamps an end time")
        expect(store.live.isEmpty, "a completed turn is no longer live")

        // A turn that did nothing but reply should say so honestly.
        let b = store.beginTurn(petSlug: "pet-b", provider: .codex)
        store.complete(b)
        expect(store.records.first?.activity == "Replied",
               "a turn with no tools reports Replied rather than a made-up summary")

        // Failures carry their own fix where we can name one.
        let c = store.beginTurn(petSlug: "pet-c", provider: .cursor)
        store.fail(c, message: "Error: Authentication required. Please run 'agent login' first.",
                   provider: .cursor)
        expect(store.records.first?.state == .failed, "a failed turn is marked failed")
        expect(store.records.first?.remedy == .signIn(.cursor),
               "a sign-in failure offers Sign in inline")

        let d = store.beginTurn(petSlug: "pet-d", provider: .codex)
        store.fail(d, message: "ENOENT: no such file or directory", provider: .codex)
        expect(store.records.first?.remedy == nil,
               "an ordinary failure offers no bogus remedy")

        expect(ActivityStore.shortFailure("line one\nline two") == "line one",
               "a failure row shows the first line only")
        expect(ActivityStore.shortFailure(String(repeating: "x", count: 300)).count == 90,
               "a long failure is truncated to fit one row")

        let totals = store.totals()
        expect(totals.turns == 4 && totals.failures == 2, "totals count turns and failures across every pet")

        // --- persistence ---
        // A turn still running when the app quit did not fail; we never found
        // out how it ended. It settles to `interrupted`, which is its own
        // state precisely so the feed doesn't have to claim otherwise.
        let stale = store.records.first { $0.state == .done }
        var pretendLive = stale!
        pretendLive.state = .live
        pretendLive.endedAt = nil
        let settled = ActivityStore.settleStaleTurns([pretendLive])
        expect(settled.first?.state == .interrupted,
               "a turn left live by a quit settles to interrupted, not failed")
        expect(settled.first?.endedAt != nil, "a settled turn gets an end time")
        expect(settled.first?.activity.contains("Interrupted") == true,
               "an interrupted turn says so plainly")

        var done = stale!
        done.state = .done
        expect(ActivityStore.settleStaleTurns([done]).first?.state == .done,
               "settling leaves finished turns alone")

        var old = stale!
        old = ActivityStore.Record(id: old.id, petSlug: old.petSlug, provider: old.provider,
                                   state: .done,
                                   startedAt: Date().addingTimeInterval(-ActivityStore.retention - 60),
                                   endedAt: nil, lastTool: nil, lastToolDetail: nil,
                                   toolCalls: 0, usageNote: nil, failure: nil, remedy: nil)
        expect(ActivityStore.prune([old]).isEmpty, "turns past the retention window are dropped")
        expect(ActivityStore.prune([stale!]).count == 1, "recent turns are kept")

        // The file has to survive a round trip or "what did everyone do
        // yesterday" silently becomes "what did everyone do since launch".
        if let data = try? JSONEncoder().encode(store.records),
           let back = try? JSONDecoder().decode([ActivityStore.Record].self, from: data) {
            expect(back.count == store.records.count, "the feed round-trips through JSON")
            expect(back.contains { $0.remedy == .signIn(.cursor) },
                   "a remedy survives the round trip")
            expect(back.contains { $0.state == .failed }, "states survive the round trip")
        } else {
            fail("the feed failed to encode or decode")
        }

        store.clear()
        expect(store.records.isEmpty, "clearing empties the feed")
    }

    // MARK: harness

    private static func section(_ name: String) { print("  \(name)") }
    private static func skip(_ why: String) { print("    skip  \(why)") }
    private static func fail(_ why: String) { failures += 1; checks += 1; print("    FAIL  \(why)") }
    private static func expect(_ condition: Bool, _ description: String) {
        checks += 1
        if condition { print("    ok    \(description)") }
        else { failures += 1; print("    FAIL  \(description)") }
    }
}

// MARK: - Headless edge-case self-test

/// Failure paths that need a real subprocess: a CLI dying mid-turn, a second
/// message arriving while one is in flight, a working directory that no longer
/// exists, and cleanup on quit. These are the ones that bite real users, and
/// none of them are reachable from a pure-logic test.
///
///     "…/Mini Pet Agents" --self-test-edges [--provider codex]
enum EdgeSelfTest {
    private static var failures = 0
    private static var checks = 0

    /// Uses the first agent that is installed, unless one is named.
    static func run(provider asked: AgentProvider?) -> Never {
        setvbuf(stdout, nil, _IONBF, 0)
        print("")
        let choices = asked.map { [$0] } ?? [.codex, .claude, .copilot, .gemini, .opencode, .cursor]
        guard let provider = choices.first(where: { AgentSelfTest.installedBinary(for: $0) != nil }) else {
            print("Not run: \(asked.map { "\($0.displayName) is not" } ?? "no agent is") installed on this Mac.")
            fflush(stdout)
            exit(1)
        }
        print("  edge cases via \(provider.rawValue)")
        badWorkingDirectory(provider)
        busyDuringTurn(provider)
        killedMidTurn(provider)
        terminateIsClean(provider)
        AgentSelfTest.cleanUp()
        print("")
        print(failures == 0
              ? "All \(checks) edge-case checks passed."
              : "\(failures) of \(checks) edge-case checks failed.")
        fflush(stdout)
        exit(failures == 0 ? 0 : 1)
    }

    /// E-08 — a stale per-pet working directory must produce a visible error,
    /// not a pet stuck in the thinking pose forever.
    private static func badWorkingDirectory(_ provider: AgentProvider) {
        let session = AgentSelfTest.session(provider)
        session.workingDirectory = URL(fileURLWithPath: "/nope/does/not/exist-\(UUID().uuidString)")
        var reported: String?
        var settled = false
        session.onError = { if reported == nil { reported = $0 }; settled = true }
        session.onTurnComplete = { settled = true }
        session.start()
        pump(until: { session.isRunning }, for: 10)
        session.send(message: "hello")
        pump(until: { settled }, for: 25)
        session.terminate()

        expect(settled, "E-08 a missing working directory settles instead of hanging")
        expect(reported?.isEmpty == false, "E-08 the failure is reported to the user")
        expect(!session.isBusy, "E-08 the session doesn't stay busy afterwards")
    }

    /// E-05 — the agent counts as busy for as long as its turn runs, and not
    /// after. That a second message is refused meanwhile is a feature check.
    private static func busyDuringTurn(_ provider: AgentProvider) {
        let session = AgentSelfTest.session(provider)
        session.start()
        pump(until: { session.isRunning }, for: 15)
        session.send(message: "Count slowly to twenty, one number per line.")
        pump(until: { !session.isBusy }, for: 1)
        expect(session.isBusy, "E-05 the session reports busy during a turn")
        session.interrupt()
        expect(!session.isBusy, "E-05 and not once the turn is stopped")
        session.terminate()
    }

    /// E-03 — the CLI dying mid-turn must surface and clear, so the pet
    /// recovers rather than sitting in the thinking pose.
    private static func killedMidTurn(_ provider: AgentProvider) {
        let session = AgentSelfTest.session(provider)
        var settled = false, hasBegun = false
        session.onText = { _ in hasBegun = true }
        session.onError = { _ in settled = true }
        session.onTurnComplete = { settled = true }
        session.onProcessExit = { settled = true }
        session.start()
        pump(until: { session.isRunning }, for: 15)
        session.send(message: "Count to four hundred in words, one number per line.")
        pump(until: { hasBegun || settled }, for: 30)

        // Kill the child out from under the session.
        // Only this process's own children: matching by name would also end
        // whatever the person at this Mac is running.
        _ = shell("/usr/bin/pkill", ["-KILL", "-P", "\(getpid())"])
        pump(until: { settled }, for: 25)
        let busyAfter = session.isBusy
        session.terminate()

        expect(settled, "E-03 a killed CLI is noticed rather than hanging the turn")
        expect(!busyAfter, "E-03 the session clears busy so the pet can recover")
    }

    /// E-12 — quitting with a turn in flight must leave nothing behind, and
    /// terminate must be safe to call twice.
    private static func terminateIsClean(_ provider: AgentProvider) {
        let session = AgentSelfTest.session(provider)
        session.start()
        pump(until: { session.isRunning }, for: 15)
        session.send(message: "Count slowly to fifty, one number per line.")
        pump(until: { session.isBusy }, for: 10)
        session.terminate()
        pump(until: { !session.isRunning }, for: 5)

        expect(!session.isRunning, "E-12 terminate stops the session")
        expect(!session.isBusy, "E-12 terminate clears the busy flag")
        session.terminate()   // must not crash
        expect(true, "E-12 terminate is safe to call twice")
        pump(until: { shell("/usr/bin/pgrep", ["-P", "\(getpid())"]) != 0 }, for: 5)
        expect(shell("/usr/bin/pgrep", ["-P", "\(getpid())"]) != 0, "E-12 and leaves no process running")
    }

    // MARK: harness

    @discardableResult
    private static func shell(_ path: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run(); p.waitUntilExit(); return p.terminationStatus } catch { return -1 }
    }

    private static func pump(until condition: () -> Bool, for seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition(), Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
    }

    private static func expect(_ condition: Bool, _ description: String) {
        checks += 1
        if condition { print("    ok    \(description)") }
        else { failures += 1; print("    FAIL  \(description)") }
    }
}

// MARK: - petdex, live

/// `--self-test-petdex [word] [--pictures folder]` asks petdex.dev for real: the
/// list, a search, one pet, and adding it to an empty folder. With a folder for
/// pictures it also draws the window where pets are added, off screen.
enum PetdexSelfTest {
    static func run(word: String, pictures: URL?) {
        setvbuf(stdout, nil, _IONBF, 0)
        Task { @MainActor in
            var failures = 0
            func expect(_ ok: Bool, _ what: String) {
                if !ok { failures += 1 }
                print("    \(ok ? "ok  " : "FAIL")  \(what)")
            }
            print("  petdex.dev, live")
            // Somebody who types fast searches again before the list is here.
            let first = Task { await Petdex.shared.ask() }
            await Task.yield()
            await Petdex.shared.ask()
            expect(Petdex.shared.stage == .ready, "the list arrives, with \(Petdex.shared.pets.count) pets, and a second search waits for it too")
            await first.value
            expect(Petdex.shared.stage == .ready && !Petdex.shared.pets.isEmpty, "and the first one changes nothing afterwards")
            let found = Petdex.search(word, in: Petdex.shared.pets)
            expect(!found.isEmpty, "\"\(word)\" finds \(found.count)")
            if let pet = found.first {
                let files = FileManager.default, home = files.temporaryDirectory.appendingPathComponent("mpa-petdex-\(UUID().uuidString)")
                do {
                    let folder = try await Petdex.shared.fetch(pet)
                    expect((PetPack.load(from: folder)?.frames.count ?? 0) == PetState.allCases.count, "\(pet.name) arrives with every movement")
                    try PetLibrary.add(folder, as: pet.slug, to: home)
                    expect(try files.contentsOfDirectory(atPath: home.path) == [pet.slug], "and can be added")
                } catch { expect(false, "\(pet.name): \(error.localizedDescription)") }
                try? files.removeItem(at: home)
            }
            if let pictures { expect(await NotchSnapshots.addPet(searching: word, into: pictures), "the window is drawn") }
            Petdex.shared.forgetPreviews()
            print(failures == 0 ? "petdex works." : "\(failures) failed.")
            exit(failures == 0 ? 0 : 1)
        }
    }
}

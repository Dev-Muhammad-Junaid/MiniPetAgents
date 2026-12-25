import AppKit
import SwiftUI

/// `--snapshot-notch <folder>` draws every state of the notch into PNG files.
///
/// Each state is laid out in a window beyond the edge of the display, and the
/// app then draws its own layers into an image. That needs no Screen Recording
/// permission, and nobody's pointer, screen or history is touched, so it can
/// run while the Mac is in use.
enum NotchSnapshots {
    private static var windows: [NSWindow] = []

    /// The built-in display of a 14-inch MacBook Pro, in points.
    static let notched = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1512, height: 982), safeTop: 32,
                                       left: CGRect(x: 0, y: 950, width: 663.5, height: 32),
                                       right: CGRect(x: 848.5, y: 950, width: 663.5, height: 32), menuBar: 33)
    /// The 2026 model with a Dynamic Island, from its reported measurements.
    static let island = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1512, height: 982), safeTop: 40,
                                      left: CGRect(x: 0, y: 942, width: 726.5, height: 40),
                                      right: CGRect(x: 785.5, y: 942, width: 726.5, height: 40), menuBar: 40)
    static let plain = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1920, height: 1080), safeTop: 0,
                                     left: nil, right: nil, menuBar: 24)

    static func run(into folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        PuppetStage.shared.isFilming = true
        let states: [PetState] = [.idle, .running, .waiting, .review, .failed]
        PetLibrary.shared.pets.forEach { SpriteCache.shared.loadNow(slug: $0.slug, states: states) }
        NotchDemoData.reset()

        func pet(_ i: Int) -> String? { PetLibrary.shared.pets.dropFirst(i).first?.slug }
        func shot(_ name: String, _ g: NotchGeometry = notched, _ stage: NotchStages.Stage = .expanded,
                  front: Int = 0, _ set: (NotchModel) -> Void = { _ in }) {
            let model = NotchModel(geometry: g)
            model.isDemo = false
            model.actions.frontChanged = { [weak model] in model?.talk = .init(pet: model?.front?.id) }
            NotchDemoData.fill(model, front: pet(front))
            model.stage = stage
            set(model)
            show(name, model)
        }

        shot("01-resting-working", notched, .resting)
        shot("02-resting-needs-you", notched, .resting) { m in m.notice = pet(1).map { .init(pet: $0, status: .needsYou) } }
        shot("03-resting-done", notched, .resting) { m in m.notice = pet(2).map { .init(pet: $0, status: .done) } }
        shot("04-pets")
        shot("05-pet-open") { $0.openPet(true) }
        shot("06-asking", front: 1) { m in
            m.openPet(true)
            m.actions.decide = { _, decision in decided.append("\(decision)") }
        }
        shot("07-chat") { $0.show(.chat) }
        shot("08-chat-asking", front: 1) { $0.show(.chat) }
        shot("09-activity") { $0.show(.activity) }
        shot("10-empty") { $0.setPets([], front: nil) }
        shot("11-everyone-out") { $0.setPets([], front: nil); $0.awayCount = 3 }
        shot("12-question", front: 1) { m in
            m.openPet(true)
            m.asks = pet(1).map { [.init(pet: $0, request: question)] } ?? []
        }
        shot("13-plan", front: 1) { m in
            m.openPet(true)
            m.asks = pet(1).map { [.init(pet: $0, request: plan)] } ?? []
        }
        shot("14-island-resting", island, .resting)
        shot("15-island-pets", island)
        shot("16-plain-resting", plain, .resting)
        shot("17-plain-pets", plain)
        shot("18-mid-swipe") { $0.move { $0.drag(points: -41, dt: 0.016) } }
        shot("19-chat-empty", front: 4) { $0.show(.chat) }
        shot("20-pet-failed", front: 3) { $0.openPet(true) }
        shot("22-elsewhere") { m in
            var s = SessionWatcher.Session(id: "elsewhere", folder: NSHomeDirectory() + "/Projects/shop", host: .init(name: "Terminal", pid: 0), look: "iris")
            s.status = .working
            s.startedAt = Date(timeIntervalSinceNow: -74)
            s.steps = [.init(tool: "Read", detail: "Cart.tsx"), .init(tool: "Edit", detail: "Cart.tsx"), .init(tool: "Bash", detail: "npm test")]
            m.setPets(m.pets + [NotchModel.pet(from: s)], front: s.id)
            m.bringToFront(s.id)
            m.openPet(true)
        }
        shot("21-welcome") { m in
            m.greeting = Welcome.greeting(for: Welcome.pairs(for: [.claude, .codex, .cursor]), found: [.claude, .codex, .cursor])
        }
        shot("23-welcome-own-pets") { m in
            m.greeting = Welcome.greeting(for: Welcome.pairs(for: [.claude, .codex, .cursor], among: m.pets.map(\.id)), found: [.claude, .codex, .cursor], own: m.pets.count)
        }
        shot("25-asking-change", front: 1) { m in
            m.openPet(true)
            m.asks = pet(1).map { [.init(pet: $0, request: change)] } ?? []
        }
        shot("26-chat-asking-change", front: 1) { m in
            m.show(.chat)
            m.asks = pet(1).map { [.init(pet: $0, request: change)] } ?? []
        }
        shot("27-asking-new-file", front: 1) { m in
            m.openPet(true)
            m.asks = pet(1).map { [.init(pet: $0, request: newFile)] } ?? []
        }
        shot("28-asking-service", front: 1) { m in
            m.openPet(true)
            m.asks = pet(1).map { [.init(pet: $0, request: issue)] } ?? []
        }
        // Increase Contrast, and Differentiate Without Colour.
        isStrong = true
        shot("40-contrast-pet-open") { $0.openPet(true) }
        shot("41-contrast-asking", front: 1) { $0.openPet(true) }
        shot("42-contrast-chat") { $0.show(.chat) }
        shot("43-contrast-activity") { $0.show(.activity) }
        shot("44-contrast-resting", notched, .resting)
        isStrong = false
        shot("24-new-pets") { $0.greeting = Welcome.introduction(to: ["ghost"], isAnswered: false) }

        for (i, page) in SettingsRoute.Page.allCases.enumerated() {
            let route = SettingsRoute()
            route.page = page
            route.pet = pet(0)
            let w = NSWindow(contentRect: CGRect(x: 9_000, y: 0, width: 760, height: 560), styleMask: [.titled],
                             backing: .buffered, defer: false)
            w.identifier = .init("3\(i)-settings-\(page.rawValue)")
            w.appearance = NSAppearance(named: .darkAqua)
            w.contentView = NSHostingView(rootView: SettingsView(route: route, controller: nil))
            w.setFrameOrigin(NSPoint(x: 9_000, y: 0))
            w.orderFrontRegardless()
            windows.append(w)
        }

        // Long enough for SwiftUI to lay out and for text to be drawn.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            // Our own pets are drawn as they would look a moment into what they do.
            PuppetStage.shared.develop(to: 0)
            PuppetStage.shared.develop(to: 2.1)
            var failed = 0
            for w in windows where !write(w, to: folder.appendingPathComponent((w.identifier?.rawValue ?? w.title) + ".png")) { failed += 1 }
            print("\(windows.count - failed) of \(windows.count) states drawn in \(folder.path)")
            fflush(stdout)
            guard CommandLine.arguments.contains("--spoken") else { exit(failed == 0 ? 0 : 1) }
            setvbuf(stdout, nil, _IOLBF, 0)
            for w in windows {
                windows.forEach { $0 === w ? $0.orderFrontRegardless() : $0.orderOut(nil) }
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
                let words = Spoken.windows().flatMap { Spoken.all(in: $0.element) }
                print("\n== \(w.identifier?.rawValue ?? w.title)")
                words.forEach { print("   \($0)") }
                var wrong = words.isEmpty ? ["says nothing"] : Spoken.problems(in: words, isNotch: w.identifier == nil)
                if w.title == "06-asking" {
                    // Pressed from the keyboard, the way VoiceOver does it.
                    words.first { $0.label == "Allow once" }.map { _ = Spoken.press($0) }
                    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
                    if decided != ["allow"] { wrong.append("“Allow once” can't be pressed") }
                }
                wrong.forEach { print("   ✗ \($0)") }
                if !wrong.isEmpty { failed += 1 }
            }
            print("\n\(windows.count - failed) of \(windows.count) windows read well")
            exit(failed == 0 ? 0 : 1)
        }
    }

    /// The window where pets are added: as it opens, and with a search in it.
    /// Uses petdex.dev for real, so it is not part of `run`.
    @MainActor
    static func addPet(searching word: String, into folder: URL) async -> Bool {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        PuppetStage.shared.isFilming = true
        let first = AddPetWindowController.window(for: AddPetView()), second = AddPetWindowController.window(for: AddPetView(search: word))
        for (i, w) in [first, second].enumerated() {
            w.setFrameOrigin(NSPoint(x: 9_000 + i * 900, y: 0))
            w.orderFrontRegardless()
        }
        // Until every pet on the first page has arrived, or half a minute.
        let wanted = Petdex.search(word, in: Petdex.shared.pets).prefix(10).map(\.preview) + Welcome.starters
        for _ in 0..<120 where !wanted.allSatisfy({ LivePet.of($0) != nil || SpriteCache.shared.strip(slug: $0, state: .idle) != nil }) {
            try? await Task.sleep(for: .milliseconds(250))
        }
        try? await Task.sleep(for: .milliseconds(600))
        PuppetStage.shared.develop(to: 0)
        PuppetStage.shared.develop(to: 1)
        let done = [write(first, to: folder.appendingPathComponent("40-add-a-pet.png")), write(second, to: folder.appendingPathComponent("41-add-a-pet-search.png"))]
        return done.allSatisfy { $0 }
    }

    // MARK: Filmstrip

    private static var centre: NotchCommandCentre?
    private static var activity: NSObjectProtocol?

    /// `--film-notch <folder>` runs the real panel, off the edge of the
    /// display, through its real transitions at an eighth of their speed, and
    /// draws as many frames as it can. Motion cannot be judged from a still,
    /// and this shows each step of it.
    ///
    /// With no folder (`--time-notch`) nothing is drawn. It reports instead how
    /// long the main thread worked on each picture. The first one of an act is
    /// how long a click waits for its answer, and any heavy one after that is a
    /// stutter.
    ///
    /// `only` films some of the acts, by number, and hurries through the rest.
    static func film(into folder: URL?, only: Set<Int> = []) {
        if let folder {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            NotchMotion.slowdown = 8
            PuppetStage.shared.isFilming = true
        } else {
            PuppetStage.shared.drawsUnseen = true
        }
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Measuring animation")
        let states: [PetState] = [.idle, .running, .waiting, .review, .failed, .runRight, .runLeft]
        PetLibrary.shared.pets.forEach { SpriteCache.shared.loadNow(slug: $0.slug, states: states) }
        let c = offScreen()
        c.refresh()
        if let id = PetLibrary.shared.pets.first?.slug { c.model.bringToFront(id) }
        c.pointerMoved()
        // Each act: a name, what happens, and how long to film it.
        var acts: [(String, () -> Void, TimeInterval)] = [
            ("1-hover", {}, 0.6),
            ("2-click", { c.model.actions.expand() }, 0.7),
            ("3-next-pet", { c.model.step(1) }, 0.6),
            ("4-open-pet", { c.model.openPet(true) }, 0.6),
            ("5-chat", { c.model.show(.chat) }, 0.6),
            ("6-activity", { c.model.show(.activity) }, 0.6),
            ("7-close", { c.dismiss() }, 0.6),
        ]
        if folder == nil || only.contains(where: { $0 > 7 }) {
            // Once more, now that everything has been built.
            acts += [("8-open-again", { c.open(mode: .pets, showPet: true) }, 0.6), ("9-next-while-open", { c.model.step(1) }, 0.6),
                     ("10-chat-again", { c.model.show(.chat) }, 0.6), ("11-next-in-chat", { c.model.step(1) }, 0.6),
                     ("12-close-again", { c.dismiss() }, 0.6)]
        }
        // Written once filming is over: saving a frame takes longer than one.
        var reel: [(String, CGImage)] = []
        func next() {
            guard !acts.isEmpty else {
                guard let folder else { exit(0) }
                let ok = reel.reduce(true) { save($1.1, to: folder.appendingPathComponent($1.0 + ".png")) && $0 }
                print("\(reel.count) frames in \(folder.path)")
                fflush(stdout)
                exit(ok ? 0 : 1)
            }
            let (name, act, length) = acts.removeFirst()
            let began = CACurrentMediaTime()
            if folder != nil, !only.isEmpty, !only.contains(Int(name.prefix { $0.isNumber }) ?? 0) {
                NotchMotion.slowdown = 1
                act()
                return DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: next)
            }
            guard folder != nil else { return time(name, act, for: length, then: next) }
            NotchMotion.slowdown = 8
            act()
            var frame = 0
            Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { t in
                let at = (CACurrentMediaTime() - began) / NotchMotion.slowdown
                guard at < length else { t.invalidate(); return DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: next) }
                if let panel = c.panel, panel.isVisible, let image = draw(panel, scale: 1) {
                    reel.append((String(format: "%@-%02d-%03dms", name, frame, Int(at * 1000)), image))
                }
                frame += 1
            }
        }
        // The shelf opens a second after the pointer arrives.
        DispatchQueue.main.asyncAfter(deadline: .now() + NotchSettings.hoverDelay - 0.03, execute: next)
        DispatchQueue.main.asyncAfter(deadline: .now() + 75) { exit(1) }
    }

    /// The real panel, past the edge of every display.
    private static func offScreen() -> NotchCommandCentre {
        let c = NotchCommandCentre(beyondDisplaysBy: 400)
        centre = c
        return c
    }

    /// Processor time used by the main thread, in milliseconds. Unlike the
    /// clock on the wall it does not grow when other apps keep the Mac busy.
    private static func spent() -> Double {
        var t = timespec()
        clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t)
        return Double(t.tv_sec) * 1000 + Double(t.tv_nsec) / 1_000_000
    }

    /// Asked to draw 120 times a second, as a pet on a display is, it notes what
    /// the main thread did for each picture. The passes of the run loop would not
    /// tell: a picture can take one of them, or three.
    private final class Shutter: NSView {
        private(set) var work: [Double] = []
        private var before = 0.0, clock: Timer?

        override var wantsUpdateLayer: Bool { true }
        override func updateLayer() {
            let now = NotchSnapshots.spent()
            work.append(now - before)
            before = now
        }

        func open() {
            work = []
            before = NotchSnapshots.spent()
            clock = Timer.scheduledTimer(withTimeInterval: 1.0 / 120, repeats: true) { [weak self] _ in self?.needsDisplay = true }
        }

        func close() { clock?.invalidate() }
    }

    private static let shutter: Shutter = {
        let shutter = Shutter()
        let window = NSWindow(contentRect: NSRect(x: (NSScreen.screens.map(\.frame.maxX).max() ?? 4_000) + 100, y: 0, width: 8, height: 8),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = shutter
        shutter.wantsLayer = true
        window.orderFrontRegardless()
        windows.append(window)
        return shutter
    }()

    private static func time(_ name: String, _ act: () -> Void, for length: TimeInterval, then next: @escaping () -> Void) {
        shutter.open()
        act()
        DispatchQueue.main.asyncAfter(deadline: .now() + length) {
            shutter.close()
            let rest = shutter.work.dropFirst()
            print(String(format: "%-18@ first picture %5.1f ms   heaviest after it %5.1f ms   over 8.3 ms: %2d of %2d   total %4.0f ms",
                         name as NSString, shutter.work.first ?? 0, rest.max() ?? 0, rest.filter { $0 > 8.3 }.count, rest.count,
                         shutter.work.reduce(0, +)))
            fflush(stdout)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: next)
        }
    }

    private static func write(_ window: NSWindow, to url: URL) -> Bool {
        if window.styleMask.contains(.titled), let view = window.contentView,
           let page = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            // System controls draw themselves through AppKit, not into layers.
            view.cacheDisplay(in: view.bounds, to: page)
            return page.cgImage.map { save($0, to: url) } ?? false
        }
        return draw(window, scale: 2).map { save($0, to: url) } ?? false
    }

    /// Time as it passes in a film.
    private static var reelTime = 0.0, lastFrame = CACurrentMediaTime()

    private static func draw(_ window: NSWindow, scale: CGFloat, moving: Bool = false) -> CGImage? {
        guard let view = window.contentView, let layer = view.layer else { return nil }
        if centre != nil {
            let now = CACurrentMediaTime()
            reelTime += (now - lastFrame) / NotchMotion.slowdown
            lastFrame = now
            PuppetStage.shared.develop(to: reelTime)
        }
        let w = Int(view.bounds.width * scale), h = Int(view.bounds.height * scale)
        guard let canvas = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        canvas.scaleBy(x: scale, y: scale)
        if layer.contentsAreFlipped() {
            canvas.translateBy(x: 0, y: view.bounds.height)
            canvas.scaleBy(x: 1, y: -1)
        }
        if moving { pose(layer) }
        layer.render(in: canvas)
        return canvas.makeImage()
    }

    private static func save(_ image: CGImage, to url: URL) -> Bool {
        guard let file = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(file, image, nil)
        return CGImageDestinationFinalize(file)
    }

    private static let question = PermissionRequest(id: "q", provider: .claude, tool: "AskUserQuestion", input: [
        "questions": [["question": "Which database should the new service use?", "multiSelect": false, "options": [
            ["label": "Postgres", "description": "What the rest of the project uses"],
            ["label": "SQLite", "description": "One file, nothing to run"],
            ["label": "Leave it for now", "description": "Stub the storage layer"],
        ]]]])
    private static let change = PermissionRequest(id: "e", provider: .claude, tool: "Edit", input: [
        "file_path": NSHomeDirectory() + "/Projects/web/src/upload.ts",
        "old_string": """
        export async function upload(file: File) {
          const body = new FormData()
          body.append("file", file)
          const res = await fetch("/api/upload", { method: "POST", body })
          return res.json()
        }
        """,
        "new_string": """
        export async function upload(file: File) {
          const body = new FormData()
          body.append("file", file)
          const res = await fetch("/api/jobs", { method: "POST", body })
          if (!res.ok) throw new UploadError(res.status)
          const { id } = await res.json()
          return id
        }
        """], suggestions: [["type": "setMode", "mode": "acceptEdits", "destination": "session"]])
    private static let issue = PermissionRequest(id: "i", provider: .claude, tool: "mcp__github__create_issue", input: [
        "owner": "acme", "repo": "web", "title": "Uploads fail without a word", "labels": ["bug", "uploads"], "private": false,
        "body": "Files over 20 MB are dropped, and nobody is told.\n\nSteps:\n1. Open the upload page\n2. Choose a large file"],
        suggestions: [["type": "addRules", "rules": [["toolName": "mcp__github__create_issue"]]]])
    private static let newFile = PermissionRequest(id: "n", provider: .claude, tool: "Write", input: [
        "file_path": NSHomeDirectory() + "/Projects/web/src/errors.ts",
        "content": "export class UploadError extends Error {\n  constructor(readonly status: number) {\n    super(`Upload failed with ${status}`)\n  }\n}\n"])
    private static let plan = PermissionRequest(id: "p", provider: .claude, tool: "ExitPlanMode", input: [
        "plan": "**Move uploads to a queue**\n\n1. Add a `jobs` table and a small worker\n2. Change the upload route to enqueue and return at once\n3. Show progress in the header\n4. Keep the old route behind a flag for one release"])

    private static var isStrong = false
    private static var decided: [String] = []

    private static func show(_ name: String, _ model: NotchModel) {
        let size = NSSize(width: 860, height: max(520, model.shelfSize.height + 40))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.title = name
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        let host = NSHostingView(rootView: SnapshotStage(model: model).frame(width: size.width, height: size.height)
            .environment(\._colorSchemeContrast, isStrong ? .increased : .standard)
            .environment(\._accessibilityDifferentiateWithoutColor, isStrong))
        host.safeAreaRegions = []
        window.contentView = host
        // Past the right-hand edge of every display.
        let edge = NSScreen.screens.map(\.frame.maxX).max() ?? 4_000
        window.setFrameOrigin(NSPoint(x: edge + 200, y: 0))
        window.orderFrontRegardless()
        windows.append(window)
    }
}

/// A stand-in for the top of a display: wallpaper, menu bar, and the camera
/// housing drawn over everything, so anything hidden behind it is obvious.
private struct SnapshotStage: View {
    let model: NotchModel

    var body: some View {
        let g = model.geometry
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(hex: 0x3A4A6B), Color(hex: 0x6B5B7B), Color(hex: 0xC08A6A)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Rectangle().fill(.black.opacity(0.28)).frame(height: g.band)
            NotchRootView(model: model)
            if let cutout = g.cutout {
                Group {
                    if g.housing == .island { Capsule().fill(.black).frame(width: cutout.width, height: cutout.height * 0.72).padding(.top, 5) }
                    else { NotchShape(size: cutout.size, ear: 4, radius: 9).fill(.black).frame(width: cutout.width, height: cutout.height) }
                }
            }
        }
    }
}

// MARK: - Tour

extension NotchSnapshots {
    /// `--film-tour <folder> <part>` plays one of five parts of a visit to the
    /// notch, slowed down so that no frame is missed. The parts can be filmed at
    /// the same time. `scripts/make-demo-video.swift` joins them and draws the
    /// pointer. Everything the pets do in it is sample data.
    static func tour(into folder: URL, part: Int) {
        let slow = 8.0, settle = 1.8
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        PuppetStage.shared.isFilming = true
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Filming")
        PetLibrary.shared.pets.forEach { SpriteCache.shared.loadNow(slug: $0.slug, states: PetState.allCases) }
        let c = offScreen(), m = c.model, notch = c.pointerLocation()
        var isAway = false
        c.pointerLocation = { isAway ? NSPoint(x: notch.x, y: notch.y - 800) : notch }

        let typed = "Now write a short release note"
        let answer = "Done. It covers the new checkout and both fixes, in plain words."
        let start = [0, 8.2, 15.4, 22.2, 30.0][part - 1], end = [8.2, 15.4, 22.2, 30.0, 36.4][part - 1]
        NotchDemoData.reset(at: Date(timeIntervalSinceNow: settle - start))
        NotchDemoData.isTour = true
        NotchDemoData.isCalm = part < 3
        NotchDemoData.reply = nil
        if part > 2 { NotchDemoData.answered() }
        let wrote = NotchDemoData.Errand(status: .done, word: "Done", caption: "The release note is ready", from: 19.4, to: 21)
        if part > 3 { NotchDemoData.sent(typed); NotchDemoData.reply = answer; NotchDemoData.errand = wrote }

        var shop = SessionWatcher.Session(id: "shop", folder: NSHomeDirectory() + "/Projects/shop", host: .init(name: "Terminal", pid: 0), look: "iris")
        shop.status = .working
        shop.startedAt = Date(timeIntervalSinceNow: settle + 26 - start - 74)
        shop.steps = [.init(tool: "Read", detail: "Cart.tsx"), .init(tool: "Edit", detail: "Cart.tsx"), .init(tool: "Bash", detail: "npm test")]
        let guest = NotchModel.pet(from: shop)
        if part == 5 { NotchDemoData.visitor = guest }
        c.refresh()

        func begin(with id: String, _ mode: NotchModel.Mode = .pets) {
            c.open(mode: .pets)
            m.bringToFront(id)
            m.openPet(true)
            m.show(mode)
        }
        var cues: [(TimeInterval, () -> Void)] = []
        switch part {
        case 1:
            m.bringToFront("bolt")
            cues = [(2.4, { c.pointerMoved() }), (4.6, { m.actions.expand() }), (6.2, { m.openPet(true) })]
        case 2:
            begin(with: "bolt")
            cues = [(8.8, { m.step(1) }),
                    (10.4, { NotchDemoData.isCalm = false; c.refresh(); m.actions.layoutChanged() }),
                    (13.2, { if let ask = m.frontAsk { m.actions.decide(ask, .allow) } })]
        case 3:
            begin(with: "ember")
            func now(_ e: NotchDemoData.Errand) { NotchDemoData.errand = e; c.refresh(); m.actions.layoutChanged() }
            cues = [(15.5, { now(.init(status: .done, word: "Done", caption: "Pushed to main", from: -46, to: 15.5)) }),
                    (16.1, { m.show(.chat) })]
            for i in 1...typed.count { cues.append((17.2 + 1.7 * Double(i) / Double(typed.count), { m.draft = String(typed.prefix(i)) })) }
            cues += [(19.4, { m.sendDraft(); now(.init(status: .working, word: "Scribbling", caption: "Writing the note", from: 19.4, to: nil)) }),
                     (21.0, { NotchDemoData.reply = answer; now(wrote) })]
        case 4:
            begin(with: "ember", .chat)
            cues = [(22.5, { m.show(.activity) }),
                    (26.0, { NotchDemoData.visitor = guest; c.refresh(); m.show(.pets) }),
                    (26.05, { if !m.isPetOpen { m.openPet(true) } }),
                    (27.4, { m.select(id: guest.id) })]
        default:
            begin(with: guest.id)
            cues = [(30.4, { isAway = true; c.dismiss(); c.pointerMoved() }),
                    (32.2, { NotchDemoData.isFinished = true; c.refresh(); c.announce("bolt", .done, for: 3 * slow) })]
        }

        let desk = DispatchQueue(label: "film"), group = DispatchGroup()
        let nothing = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        DispatchQueue.main.asyncAfter(deadline: .now() + settle) {
            NotchMotion.slowdown = slow
            NotchMotion.clockStart = Date()
            let began = CACurrentMediaTime()
            var count = 0
            Timer.scheduledTimer(withTimeInterval: slow / 60, repeats: true) { timer in
                let now = start + (CACurrentMediaTime() - began) / slow
                guard now < end else {
                    timer.invalidate()
                    return group.notify(queue: .main) { print("part \(part): \(count) frames"); fflush(stdout); exit(0) }
                }
                while let cue = cues.first, cue.0 <= now { cues.removeFirst(); cue.1() }
                if let layer = c.panel?.contentView?.layer, layer.speed == 1 {
                    // Slow the sprites and rings too, without a jump.
                    let t = CACurrentMediaTime()
                    layer.timeOffset = layer.convertTime(t, from: nil)
                    layer.beginTime = t
                    layer.speed = Float(1 / slow)
                }
                let panel = c.panel.flatMap { $0.isVisible ? $0 : nil }
                let image = panel.flatMap { draw($0, scale: 2, moving: true) } ?? nothing
                let file = folder.appendingPathComponent(String(format: "%06d.png", Int(now * 1000)))
                desk.async(group: group) { _ = save(image, to: file) }
                count += 1
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 150) { exit(1) }
    }

    /// `render(in:)` draws what a layer is set to, not what an animation shows
    /// at the moment. Sprites and rings are endless animations, so give those
    /// layers the look they have right now.
    private static func pose(_ layer: CALayer) {
        for key in layer.animationKeys() ?? [] {
            guard let loop = layer.animation(forKey: key), loop.repeatCount > 1_000, let now = layer.presentation() else { continue }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            switch (loop as? CAPropertyAnimation)?.keyPath {
            case "contents": layer.contents = now.contents
            case "opacity":  layer.opacity = now.opacity
            default:         layer.transform = now.transform; layer.opacity = now.opacity
            }
            CATransaction.commit()
        }
        layer.sublayers?.forEach(pose)
    }
}

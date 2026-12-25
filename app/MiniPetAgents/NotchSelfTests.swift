import AppKit
import SwiftUI

/// The notch's rules, most of them once broken: opening by accident, covering
/// the tabs underneath, coming back after Escape, drawing behind the camera.
enum NotchSelfTest {
    typealias Expect = (Bool, String) -> Void

    static func run(expect: @escaping Expect, section: (String) -> Void) {
        section("notch layout"); layout(expect)
        section("notch opening and closing"); stages(expect)
        section("the row of pets"); carousel(expect)
        section("notch window"); window(expect)
        section("menu"); menu(expect)
        section("words, plans and questions"); content(expect)
        section("what you agree to"); asking(expect)
        section("first launch"); welcome(expect)
        section("live pets"); livePets(expect)
        section("for eyes and ears"); access(expect)
    }

    private static func access(_ expect: Expect) {
        func light(_ color: Color, _ contrast: ColorSchemeContrast) -> Double {
            var e = EnvironmentValues()
            (e.colorScheme, e._colorSchemeContrast) = (.dark, contrast)
            let c = color.resolve(in: e)
            return 0.2126 * Double(c.linearRed) + 0.7152 * Double(c.linearGreen) + 0.0722 * Double(c.linearBlue) + 0.05
        }
        func ratio(_ color: Color, _ contrast: ColorSchemeContrast) -> Double { light(color, contrast) / light(NotchTheme.card, contrast) }
        expect(ratio(NotchTheme.muted, .standard) >= 4.5 && ratio(NotchTheme.hairline, .standard) < 1.6, "grey text can be read on the card, and lines stay quiet")
        expect(ratio(NotchTheme.muted, .increased) >= 7 && ratio(NotchTheme.hairline, .increased) >= 3, "with Increase Contrast, both stand out much more")

        let this = AXUIElementCreateApplication(getpid())
        func word(_ role: String, _ label: String = "", value: String = "", chosen: Bool = false) -> Spoken {
            Spoken(element: this, role: role, label: label, value: value, help: "", isSelected: chosen, isEnabled: true, actions: [])
        }
        let bad = [[word("TextField")], [word("Image", "Block")], [word("StaticText", value: "push"), word("StaticText", value: "push")],
                   (1...3).map { word("Button", "\($0)", chosen: true) }]
        expect(bad.allSatisfy { Spoken.problems(in: $0, isNotch: true).count == 1 }, "the check of spoken words finds a missing name, decoration, a double and a false choice")
        expect(Spoken.problems(in: [word("Button", "Pets", chosen: true), word("Button", "Zoro, Claude, Ready", chosen: true), word("StaticText", value: "push")],
                               isNotch: true).isEmpty, "and is content where all is well")
        let said = TurnMeta.said(184, TurnUsage(inputTokens: 22_000, outputTokens: 104, costUSD: 0.28))
        expect(said.contains("$0.28") && !said.contains("3m") && !said.contains("22k"), "time and use are said in whole words (\(said))")
    }

    private static func layout(_ expect: Expect) {
        let g = NotchSnapshots.notched, island = NotchSnapshots.island, plain = NotchSnapshots.plain
        expect(g.housing == .notch && island.housing == .island && plain.housing == .none, "tells a notch, an island and a plain display apart")
        expect(g.hiddenSize == g.cutout?.size, "closed, the shelf is exactly the notch")
        let side = g.sideWidth(in: g.restingSize.width) ?? 0
        expect(side == NotchGeometry.restingSide, "resting content sits in the two sides, clear of the camera")
        expect(g.rect(for: g.restingSize).midX == g.cutout?.midX, "the shelf is centred on the camera")
        expect(island.rect(for: island.expandedSize(height: 400)).maxY < (island.cutout?.minY ?? 0), "on an island Mac the shelf stays below the island")
        expect(island.triggerZone == nil, "an island Mac does not open on hover, where the system's own island is")
        let trigger = g.triggerZone ?? .zero
        expect(!trigger.contains(CGPoint(x: (g.cutout?.minX ?? 0) - 20, y: g.screen.maxY - 10)), "resting on a menu beside the notch does not count")
        let model = NotchModel(geometry: g)
        NotchDemoData.fill(model, front: nil)
        for mode in NotchModel.Mode.allCases {
            model.stage = .expanded
            model.show(mode)
            expect(model.expandedHeight <= g.tallest, "\(mode.title) fits the display")
        }
    }

    private static func stages(_ expect: Expect) {
        var s = NotchStages()
        s.pointer(inside: true, at: 0); s.advance(to: 0.95)
        expect(s.stage == .hidden, "passing over the notch does not open it")
        s.pointer(inside: false, at: 0.96); s.advance(to: 5)
        expect(s.stage == .hidden, "leaving before a second cancels")
        s.pointer(inside: true, at: 10); s.advance(to: 11)
        expect(s.stage == .resting, "resting there for a second opens it")
        s.pointer(inside: false, at: 12); s.advance(to: 12.2); s.pointer(inside: true, at: 12.3); s.advance(to: 14)
        expect(s.stage == .resting, "slipping off for a moment does not close it")
        s.click()
        expect(s.stage == .expanded, "a click opens the panel")
        s.dismiss(); s.advance(to: 30)
        expect(s.stage == .hidden, "after Escape it stays closed with the pointer still there")
        s.pointer(inside: false, at: 31); s.pointer(inside: true, at: 32); s.advance(to: 33.1)
        expect(s.stage == .resting, "leaving and coming back opens it again")
        s.dismiss(); s.pointer(inside: false, at: 34)
        s.alert(until: 40)
        expect(s.stage == .resting && s.nextDeadline == 40, "news opens the strip by itself")
        s.advance(to: 40)
        expect(s.stage == .hidden, "and it closes by itself")
        s.expand(); s.alert(until: 50)
        expect(s.stage == .expanded, "news never interrupts an open panel")
        s.pointer(inside: true, at: 51); s.isHeld = true; s.pointer(inside: false, at: 52); s.advance(to: 90)
        expect(s.stage == .expanded, "an unsent message keeps the panel open")
        s.dismiss()
        expect(s.nextDeadline == nil, "closed, nothing is left ticking")
    }

    private static func carousel(_ expect: Expect) {
        var c = CarouselPhysics()
        c.setCount(6, keeping: 2)
        expect(c.selection == 2 && !c.isMoving, "keeps the same pet in front when the roster changes")
        c.step(by: 1); c.finish()
        expect(c.selection == 3, "steps to the next pet")
        c.select(0); c.step(by: -1); c.finish()
        expect(c.selection == 5, "goes round from the first to the last")
        c.select(1); c.finish()
        c.drag(points: -500, dt: 0.016); c.release()
        var time = 0.0
        while c.isMoving, time < 5 { c.advance(1.0 / 120); time += 1.0 / 120 }
        expect(!c.isMoving && time < 2, "a hard flick comes to rest within two seconds")
        c.setCount(1, keeping: 0); c.step(by: 1); c.finish()
        expect(c.selection == 0, "one pet stays where it is")
        c.setCount(0)
        c.step(by: 1); c.finish()
        expect(c.selection == 0, "no pets does not crash")

        let model = NotchModel(geometry: NotchSnapshots.notched)
        func pet(_ id: String) -> NotchModel.Pet {
            .init(id: id, name: id, provider: .claude, folder: "~", status: .idle, word: "", shortWord: "", caption: "", steps: [])
        }
        model.setPets(["a", "b", "c"].map(pet), front: "a")
        var heard: [(pet: String?, at: Double)] = []
        model.actions.frontChanged = { heard.append((model.front?.id, model.carousel.position)) }
        model.step(1)
        for _ in 0..<240 where model.carousel.isMoving { model.move { $0.advance(1.0 / 120) } }
        expect(heard.count == 1 && heard[0].pet == "b" && heard[0].at < 0.75, "the chat is told once, as soon as the next pet is nearer")
    }

    /// The real window, beyond the edge of the display and without the keyboard.
    private static func window(_ expect: Expect) {
        let c = NotchCommandCentre(beyondDisplaysBy: 600), g = c.model.geometry
        expect(!c.takesKeyboard && !NSScreen.screens.contains { $0.frame.intersects(g.screen) }, "the checks stay off your display and your keyboard")
        func point(at p: NSPoint) { c.pointerLocation = { p }; c.pointerMoved() }
        /// From inside the run loop, where clicks and keys come from. An animation
        /// that is started anywhere else may be skipped.
        func act(_ body: @escaping () -> Void) { DispatchQueue.main.async(execute: body); wait(0.02) }
        point(at: NSPoint(x: g.centreX, y: g.screen.maxY - 10))
        wait(0.3)
        expect(c.panel == nil, "nothing is on screen while the pointer is only passing")
        wait(NotchSettings.hoverDelay)
        expect(c.stages.stage == .resting && c.panel?.isVisible == true, "the strip appears after the delay")
        expect(c.panel?.ignoresMouseEvents == false, "a click on the strip is ours")
        point(at: NSPoint(x: g.centreX, y: g.screen.maxY - 60))
        expect(c.panel?.ignoresMouseEvents == true, "a click on a browser tab below it is not")
        act { c.open(mode: .chat) }
        wait(1)
        expect(c.model.stage == .expanded && c.model.mode == .chat, "opens straight into a chat")
        expect((c.panel?.frame.height ?? 0) >= g.topInset + g.tallest + 20, "the window has room for the highest card, and for its swing")
        point(at: NSPoint(x: g.centreX - 390, y: g.screen.maxY - 200))
        expect(c.panel?.ignoresMouseEvents == true, "a click just outside the panel goes to the app behind it")
        // It lands well within a second, or a little later on a busy Mac.
        for _ in 0..<40 where c.model.flight != nil { wait(0.1) }
        expect(c.model.flight == nil, "the travelling pet has landed")
        if let first = c.model.front?.id, c.model.pets.count > 1 {
            act { c.model.step(1) }
            for _ in 0..<40 where c.model.carousel.isMoving { wait(0.1) }
            wait(0.05)
            expect(c.model.front?.id != first && c.model.talk.pet == c.model.front?.id, "the words have followed the row to the next pet")
            c.model.bringToFront(first)
            expect(c.model.talk.pet == first, "and change at once when the row does not move")
        }
        // Something else happens in the same moment, as when a reply comes in.
        act { if let last = c.model.pets.last?.id { c.model.bringToFront(last) }; c.dismiss() }
        wait(0.1)
        expect(c.panel?.isVisible == true, "closing is a movement, whatever else happens in that moment")
        for _ in 0..<40 where c.panel?.isVisible == true { wait(0.1) }
        expect(c.panel?.isVisible == false, "closed, the window is gone from the screen")
        expect(c.stages.nextDeadline == nil, "and no timer is running")
        c.stop()
    }

    private static func menu(_ expect: Expect) {
        let menu = NSMenu()
        let pets = PetLibrary.shared.pets
        MenuBarController.fill(menu, controller: nil)
        let titles = menu.items.map(\.title)
        expect(titles.contains("Open the Notch") && titles.contains("Settings…") && titles.last == "Quit Mini Pet Agents", "leads to the notch, to settings, and out")
        expect(pets.allSatisfy { titles.contains($0.displayName) }, "lists every pet by name")
        func dead(_ m: NSMenu) -> [String] {
            m.items.flatMap { i -> [String] in
                if let sub = i.submenu { return dead(sub) }
                return i.isSeparatorItem || i.action != nil || i.isSectionHeader ? [] : [i.title]
            }
        }
        expect(dead(menu).isEmpty, "has no item that does nothing")
        expect(AppDelegate.versionsPage()?.lastPathComponent == "releases" && AppDelegate.versionsPage(["SUPublicEDKey": "key"]) == nil,
               "checking for updates opens the versions on GitHub, until there is a feed to ask")
        guard let pet = pets.first else { return }
        let ask = PermissionRequest(id: "t", provider: .claude, tool: "Bash", input: ["command": "ls"])
        menu.removeAllItems()
        MenuBarController.fill(menu, controller: nil, waiting: [(pet, ask)])
        expect(menu.items.first?.title == "\(pet.displayName) needs your OK", "puts a pet that is waiting first")
        expect(MenuBarController.icon(needsYou: false).isTemplate && !MenuBarController.icon(needsYou: true).isTemplate, "the icon follows the menu bar until a pet needs you")
    }

    private static func content(_ expect: Expect) {
        let seed = UUID()
        for work in [StatusWords.Work.thinking, .reading, .searching, .editing, .running, .web, .planning, .delegating] {
            let word = StatusWords.shortWord(for: work, seed: seed)
            expect(word.count <= 10 && word != "Working", "\(work) has a word that fits beside the notch")
        }
        expect(StatusWords.word(for: .editing, seed: seed) == StatusWords.word(for: .editing, seed: seed), "the word holds still during a turn")
        let plan = PlanMeter.read(["unifiedWindows": ["five_hour": ["utilization": 0.42, "resetsAt": 1_800_000_000], "seven_day": ["utilization": 1.7]]])
        expect(plan?.fiveHour?.used == 0.42 && plan?.week?.used == 1, "reads plan limits and never shows more than all of it")
        expect(PlanMeter.read(["other": 1]) == nil, "ignores limits it does not recognise")
        let question = PermissionRequest(id: "q", provider: .claude, tool: "AskUserQuestion", input: [
            "questions": [["question": "Which?", "options": [["label": "A", "description": "a"], ["label": "B"]]]]])
        if case .questions(let q) = question.kind { expect(q.first?.options.map(\.label) == ["A", "B"], "reads a question and its answers") }
        else { expect(false, "reads a question and its answers") }
        let long = String(repeating: "x", count: 4_000)
        let command = PermissionRequest(id: "c", provider: .claude, tool: "Bash", input: ["command": long])
        expect(command.detail == long, "never shortens a command you are asked to approve")
        let before = ActivityStore.shared.records.count
        let model = NotchModel(geometry: NotchSnapshots.notched)
        NotchDemoData.fill(model, front: nil)
        expect(ActivityStore.shared.records.count == before, "demo data never reaches your real history")
    }

    /// Someone says yes or no here, so nothing may be guessed, cut or hidden.
    private static func asking(_ expect: Expect) {
        func ask(_ tool: String, _ input: [String: Any]) -> PermissionRequest { PermissionRequest(id: "a", provider: .claude, tool: tool, input: input) }
        let refund = ask("mcp__stripe__create_refund", ["amount": 4_200, "reason": "", "notify": true, "lines": [["id": "x", "n": 1]]])
        expect(refund.wish == "use stripe: create refund", "a tool from a server goes by its own name, and is not taken for a change to a file")
        expect(refund.others == [.init(name: "amount", value: "4200"), .init(name: "lines", value: #"[{"id":"x","n":1}]"#),
                                 .init(name: "notify", value: "yes"), .init(name: "reason", value: "(empty)")], "everything it is given is shown")
        expect(ask("mcp__github__create_issue", ["body": "a\nb", "title": "t", "Zone": "z"]).others.map(\.name) == ["zone", "title", "body"], "with long texts at the end")
        expect(NotchModel.plainly("mcp__claude_ai_Gmail__send_email", "body, to") == "Using Gmail: send email", "and its name is used while it works too")
        let command = ask("Bash", ["command": "rm -rf build", "description": "Clean up", "timeout": 5, "dangerouslyDisableSandbox": true])
        expect(command.detail == "rm -rf build" && command.purpose == "Clean up" && command.others == [.init(name: "dangerously disable sandbox", value: "yes")],
               "a command also says that it leaves the sandbox")
        expect(ask("mcp__linear__create_issue", ["description": "words"]).others.map(\.value) == ["words"], "a description that is sent somewhere is not mistaken for the agent's reasons")

        let old = (1...40).map { "line \($0)" }
        var new = old
        new[9] = "ten"
        new.insert("more", at: 30)
        let change = FileChange(path: "/x", old: old.joined(separator: "\n"), new: new.joined(separator: "\n"))
        expect(change.lines.map(\.text) == ["line 8", "line 9", "line 10", "ten", "line 11", "line 12", "", "line 29", "line 30", "more", "line 31", "line 32"]
               && change.lines[6].kind == .gap && change.added == 2 && change.removed == 1, "a change is shown with two lines around it, and the rest left out")
        expect(FileChange(path: "/x", old: "a\n", new: "a\r\n").note == "Only its line breaks", "a change you can't see is put into words")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), file = folder.appendingPathComponent("a.txt")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = ask("Write", ["file_path": file.path, "content": "one\ntwo\n"])
        expect(first.wish == "add a file" && first.changes.first?.lines == [.init(kind: .added, text: "one"), .init(kind: .added, text: "two")], "a new file is shown in full")
        try? "one\nthree\n".write(to: file, atomically: true, encoding: .utf8)
        let second = ask("Write", ["file_path": file.path, "content": "one\ntwo\n"])
        expect(second.wish == "change a file" && second.changes.first?.lines.map(\.kind) == [.same, .removed, .added], "a file that is written anew is compared with the one on disk")
        let everywhere = ask("Edit", ["file_path": file.path, "old_string": "a", "new_string": "b", "replace_all": true])
        expect(everywhere.changes.first?.note == "Everywhere in the file", "and one that is changed in every place says so")
        expect(ask("Edit", ["file_path": file.path]).changes.isEmpty && ask("Edit", ["file_path": file.path]).detail == file.path, "without the change, there is still the file")

        expect("a\u{202E}b\u{200B}c\u{E0041}\t👩‍💻".revealed == "a‹U+202E›b‹U+200B›c‹U+E0041›    👩‍💻", "characters that can't be seen are shown, and emoji stay whole")

        let mixed = "one\ntwo 👩‍👩‍👧‍👦👩‍👩‍👧‍👦 é\r\n" + String(repeating: "ü", count: 30), parts = mixed.pieces(of: 12)
        expect(parts.joined() == mixed && parts.count > 4 && parts.joined(separator: "|").replacingOccurrences(of: "|", with: "").count == mixed.count && parts.first == "one\n",
               "a long text is cut at the end of a line, and never inside a character")

        // What a program wrote can have a megabyte in one line.
        let start = Date(), long = String(repeating: "abc ", count: 250_000)
        let huge = [ask("Write", ["file_path": "/nowhere/app.min.js", "content": long]), ask("Bash", ["command": long]),
                    ask("Write", ["file_path": "/nowhere/a.txt", "content": String(repeating: "b\n", count: 20_000)])]
        let model = NotchModel(geometry: NotchSnapshots.notched)
        NotchDemoData.fill(model, front: nil)
        guard let pet = model.front else { return }
        for request in huge {
            let host = NSHostingView(rootView: AskCard(model: model, pet: pet, ask: .init(pet: pet.id, request: request)).frame(width: 732, height: 298))
            host.frame = NSRect(x: 0, y: 0, width: 732, height: 298)
            host.layoutSubtreeIfNeeded()
        }
        let took = -start.timeIntervalSinceNow
        // An Intel Mac takes longer: 1.1 s on GitHub's, against 0.2 s on Apple silicon.
        #if arch(x86_64)
        let limit = 3.0
        #else
        let limit = 1.0
        #endif
        expect(took < limit, String(format: "a megabyte in one line, or 20,000 lines, do not hold up the app (%.2f s for three)", took))

        let four = ask("AskUserQuestion", ["questions": [["question": "Which?", "options": (1...4).map { ["label": "\($0)"] }]]])
        for (w, h) in [(1024, 640), (1280, 800), (1440, 900), (1512, 982)] {
            let g = NotchGeometry(screen: CGRect(x: 0, y: 0, width: w, height: h), safeTop: 0, left: nil, right: nil, menuBar: 24), model = NotchModel(geometry: g)
            NotchDemoData.fill(model, front: pet.id)
            model.stage = .expanded
            model.openPet(true)
            let fits = (huge + [four, ask("ExitPlanMode", ["plan": "x"])]).allSatisfy { request in
                model.asks = [.init(pet: pet.id, request: request)]
                return model.frontAsk != nil && model.expandedHeight <= g.tallest && model.detailHeight >= 200
            }
            expect(fits, "on a display of \(w) × \(h) the buttons of every question stay in sight")
        }
    }

    private static func welcome(_ expect: Expect) {
        let all = Welcome.pairs(for: [.copilot, .claude, .cursor])
        expect(all.map(\.provider) == [.claude, .cursor, .copilot] && all.map(\.slug) == ["pip", "moss", "ember"], "one pet for each agent found")
        expect(Welcome.pairs(for: []).map(\.slug) == ["pip"], "one pet even with no agent installed")
        expect(Welcome.greeting(for: Welcome.pairs(for: []), found: []).kind == .noAgent, "and it says an agent is missing")
        let own = Welcome.pairs(for: [.claude, .cursor], among: ["ghost", "cat", "robot"])
        expect(own.map(\.slug) == ["ghost", "cat"] && own.map(\.provider) == [.claude, .cursor], "pets you already have get the agents, as far as they go round")
        expect(Welcome.greeting(for: own, found: [.claude, .cursor], own: 3).text == "They run Claude and Cursor, which were already on this Mac.",
               "and are told what they run (\(Welcome.greeting(for: own, found: [.claude, .cursor], own: 3).text))")

        expect(Welcome.introduction(to: ["ghost", "cat"], isAnswered: false)?.kind == .newPets, "our pets introduce themselves to someone who has others")
        expect(Welcome.introduction(to: ["ghost", "cat"], isAnswered: true) == nil, "once")
        expect(Welcome.introduction(to: ["ghost", "pip"], isAnswered: false) == nil && Welcome.introduction(to: [], isAnswered: false) == nil,
               "and not to someone who has one of ours, or no pets at all")
        let centre = NotchCommandCentre(beyondDisplaysBy: 3_000)
        var due: NotchModel.Greeting? = Welcome.introduction(to: ["ghost"], isAnswered: false)
        centre.introduction = { due }
        expect(centre.model.greeting == nil && centre.model.stage == .hidden, "the notch does not open for that")
        centre.open()
        expect(centre.model.isDemo || centre.model.greeting?.kind == .newPets, "they are there when you open it")
        centre.dismiss()
        due = nil
        centre.open()
        expect(centre.model.greeting == nil, "and gone when you have added one yourself")
        centre.dismiss()
        centre.stop()
        for slug in Welcome.starters {
            let rows = Welcome.folder(of: slug).map { PetPack.rows(PetState.allCases, from: $0) } ?? [:]
            expect(rows.count == PetState.allCases.count, "\(slug) comes with the app, with a sheet that has every movement")
            expect(rows.values.allSatisfy { row in !row.frames.contains { SpriteHitGeometry.isBlank($0) } }, "\(slug)'s sheet has no empty frame")
            expect(rows.values.allSatisfy { row in !row.frames.contains { isCutOff($0) } }, "\(slug) is never cut off in its sheet")
        }
        guard let pip = Welcome.folder(of: "pip") else { return }
        func quickest(_ work: () -> Void) -> Double {
            (0..<3).map { _ in let began = CACurrentMediaTime(); work(); return CACurrentMediaTime() - began }.min() ?? 0
        }
        let once = quickest { _ = PetPack.loadImage(at: pip.appendingPathComponent("spritesheet.png")) }
        expect(quickest { _ = PetPack.rows([.idle], from: pip) } < once * 3, "a movement is decoded once, not again for each of its frames")
    }

    /// The pets that are drawn as they move.
    private static func livePets(_ expect: Expect) {
        let source = Bundle.main.url(forResource: "Pets", withExtension: "msl").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        expect(!source.isEmpty && PuppetRenderer.settings(in: source) == Pose.names, "the app and the shader have the same settings, in the same order")
        guard let draw = PuppetRenderer.shared else { return print("    skip  no graphics card to draw live pets with") }
        expect(Welcome.starters.allSatisfy { LivePet.of($0)?.name == $0 }, "the pets that come with the app are drawn live")
        let other = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try? Data(#"{"id": "pip", "displayName": "Pip"}"#.utf8).write(to: other.appendingPathComponent("pet.json"))
        expect(LivePet(folder: other) == nil, "somebody else's pet called Pip keeps its own pictures")
        try? FileManager.default.removeItem(at: other)

        let acts: [Act] = [.rest, .work, .ask, .done, .fail, .wave, .hop, .sleep, .held, .flung, .walk(1), .walk(-1), .dash(1), .dash(-1)]
        let steady = ["moveX", "moveY", "wide", "tall", "lean", "bend", "roll", "droop", "melt", "gloom", "busy", "pawL", "pawR"].compactMap { Pose.names.firstIndex(of: $0) }
        let places: [(PetFit, CGFloat, String)] = [(.snug, 44, "in the notch"), (.window, 80, "on the desktop")]
        for who in LivePet.allCases {
            var cut: [String] = [], blank: [String] = [], leaps: [String] = []
            for (i, act) in acts.enumerated() {
                var puppet = Puppet(who, doing: acts[(i + 5) % acts.count], seed: UInt64(i + 1))
                for _ in 0..<(40 + 7 * i) { puppet.step(1 / 60) }
                puppet.perform(act)
                for step in 0..<150 {
                    let before = puppet.pose
                    puppet.step(1 / 60)
                    if let far = steady.max(by: { abs(puppet.pose[$0] - before[$0]) < abs(puppet.pose[$1] - before[$1]) }), abs(puppet.pose[far] - before[far]) > 0.17 {
                        leaps.append("\(Pose.names[far]) in \(act)")
                    }
                    guard step % 12 == 5 else { continue }
                    for (fit, height, place) in places {
                        let side = height + 2 * fit.margin(height), size = CGSize(width: side, height: side)
                        guard let image = draw.picture(fit.pose(puppet.pose, height: height, margin: fit.margin(height), in: size, scale: 1)) else { blank.append("\(act)"); continue }
                        if SpriteHitGeometry.isBlank(image) { blank.append("\(act) \(place)") }
                        if isCutOff(image) { cut.append("\(act) \(place)") }
                    }
                }
            }
            func list(_ found: [String]) -> String { found.isEmpty ? "" : ": " + Set(found).sorted().joined(separator: ", ") }
            expect(cut.isEmpty, "\(who.name) is never cut off, in the notch or on the desktop" + list(cut))
            expect(blank.isEmpty, "\(who.name) never blinks out" + list(blank))
            expect(leaps.isEmpty, "\(who.name) flows from one thing into the next" + list(leaps))
            let turn = Puppet.loop(who, .work, count: 6), again = Puppet.loop(who, .work, count: 12)
            expect(steady.allSatisfy { abs(turn[1][$0] - again[2][$0]) < 0.05 }, "\(who.name) repeats exactly in a sheet")
        }
        var iris = Puppet(.iris)
        for _ in 0..<(75 * 30) { iris.step(1 / 30) }
        expect(iris.act == .sleep, "a pet nobody needs dozes off")
        iris.isWanted = true
        for _ in 0..<30 { iris.step(1 / 30) }
        expect(iris.act == .rest, "and wakes up when somebody comes near")
        let figure = PuppetFigure(.moss, slug: "test", doing: .rest, fit: .window)
        figure.settle(in: CGRect(x: 0, y: 0, width: 96, height: 96))
        expect(figure.covers(CGPoint(x: 48, y: 36), in: CGSize(width: 96, height: 96)) && !figure.covers(CGPoint(x: 6, y: 90), in: CGSize(width: 96, height: 96)),
               "a click on the pet counts, and one beside it goes through")
    }

    /// Whether anything is drawn on the outermost pixels, which means that the
    /// pet goes on outside its picture.
    private static func isCutOff(_ image: CGImage) -> Bool {
        let w = image.width, h = image.height
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return true }
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let p = c.data?.bindMemory(to: UInt8.self, capacity: w * h * 4) else { return true }
        let drawn = { (x: Int, y: Int) in p[(y * w + x) * 4 + 3] > 24 }
        return (0..<w).contains { drawn($0, 0) || drawn($0, h - 1) } || (0..<h).contains { drawn(0, $0) || drawn(w - 1, $0) }
    }

    private static func wait(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    }
}

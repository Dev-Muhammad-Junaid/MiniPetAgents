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
        section("first launch"); welcome(expect)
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
            expect(model.shelfSize.height <= g.screen.height * 0.7, "\(mode.title) fits the display")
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
        let away = (NSScreen.screens.map(\.frame.maxX).max() ?? 4_000) + 600
        let g = NotchGeometry(screen: CGRect(x: away, y: 0, width: 1512, height: 982), safeTop: 32,
                              left: CGRect(x: away, y: 950, width: 663.5, height: 32),
                              right: CGRect(x: away + 848.5, y: 950, width: 663.5, height: 32), menuBar: 33)
        let c = NotchCommandCentre(controller: nil, geometry: g)
        c.takesKeyboard = false
        func point(at p: NSPoint) { c.pointerLocation = { p }; c.pointerMoved() }
        point(at: NSPoint(x: g.centreX, y: g.screen.maxY - 10))
        wait(0.3)
        expect(c.panel == nil, "nothing is on screen while the pointer is only passing")
        wait(NotchSettings.hoverDelay)
        expect(c.stages.stage == .resting && c.panel?.isVisible == true, "the strip appears after the delay")
        expect(c.panel?.ignoresMouseEvents == false, "a click on the strip is ours")
        point(at: NSPoint(x: g.centreX, y: g.screen.maxY - 60))
        expect(c.panel?.ignoresMouseEvents == true, "a click on a browser tab below it is not")
        c.open(mode: .chat)
        wait(1)
        expect(c.model.stage == .expanded && c.model.mode == .chat, "opens straight into a chat")
        point(at: NSPoint(x: g.centreX - 390, y: g.screen.maxY - 200))
        expect(c.panel?.ignoresMouseEvents == true, "a click just outside the panel goes to the app behind it")
        // It lands well within a second, or a little later on a busy Mac.
        for _ in 0..<40 where c.model.flight != nil { wait(0.1) }
        expect(c.model.flight == nil, "the travelling pet has landed")
        c.dismiss()
        wait(0.9)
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

    private static func welcome(_ expect: Expect) {
        let all = Welcome.pairs(for: [.copilot, .claude, .cursor])
        expect(all.map(\.provider) == [.claude, .cursor, .copilot] && all.map(\.slug) == ["pip", "moss", "ember"], "one pet for each agent found")
        expect(Welcome.pairs(for: []).map(\.slug) == ["pip"], "one pet even with no agent installed")
        expect(!Welcome.greeting(for: Welcome.pairs(for: []), found: []).hasAgents, "and it says an agent is missing")
        for slug in Welcome.starters {
            let rows = Welcome.folder.map { PetPack.rows(PetState.allCases, from: $0.appendingPathComponent(slug)) } ?? [:]
            expect(rows.count == PetState.allCases.count, "\(slug) comes with the app and has every movement")
            let usual = PetPack.usualRows(of: slug)
            expect(rows.allSatisfy { $0.value.frames.count > (usual[$0.key]?.frames.count ?? .max) }, "\(slug) moves more smoothly than its usual sheet")
            expect((Array(rows.values) + Array(usual.values)).allSatisfy { row in !row.frames.contains { SpriteHitGeometry.isBlank($0) } }, "\(slug) never blinks out")
            expect((Array(rows.values) + Array(usual.values)).allSatisfy { row in !row.frames.contains(where: isCutOff) }, "\(slug) is never cut off at the edge of the picture")
            expect(rows.values.allSatisfy { (60 / $0.fps).truncatingRemainder(dividingBy: 1) == 0 }, "\(slug) shows every frame for the same time")
        }
        guard let pip = Welcome.folder(of: "pip") else { return }
        func quickest(_ work: () -> Void) -> Double {
            (0..<3).map { _ in let began = CACurrentMediaTime(); work(); return CACurrentMediaTime() - began }.min() ?? 0
        }
        let once = quickest { _ = PetPack.loadImage(at: pip.appendingPathComponent("smooth/idle.webp")) }
        expect(quickest { _ = PetPack.rows([.idle], from: pip) } < once * 6, "a movement is decoded once, not again for each of its frames")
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

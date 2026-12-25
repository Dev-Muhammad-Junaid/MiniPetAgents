import AppKit
import SwiftUI

/// Owns the notch panel: when it is on screen, what the pointer, trackpad and
/// keyboard do to it, and keeping its model in step with the pets.
///
/// While the shelf is closed its window is not on screen at all. Nothing is
/// drawn, nothing ticks, and there is nothing over the menu bar to swallow a
/// click. The only thing left running is a pointer monitor that compares one
/// rectangle when the mouse moves.
final class NotchCommandCentre: NSObject {
    private weak var controller: PetAgentsController?
    let model: NotchModel
    private(set) var stages = NotchStages()
    private(set) var panel: NotchPanel?
    /// Off for tests, which must never take the keyboard from the app in use.
    var takesKeyboard = true
    /// Tests say where the pointer is, so they never have to move the real one.
    var pointerLocation: () -> NSPoint = { NSEvent.mouseLocation }
    private var deadline: Timer?
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private var refreshWork: DispatchWorkItem?
    private var lastStatus: [String: PetStatus] = [:]

    // Trackpad
    private var link: CADisplayLink?
    /// Stands in for the display link when the window is on no display, as it
    /// is in the filmstrip.
    private var metronome: Timer?
    private var isSwiping = false
    private var lastSwipeAt: TimeInterval = 0
    private var wheelTravel: CGFloat = 0

    /// Who has something to say when the shelf is opened. Nobody in checks and
    /// films, which have no app around them.
    lazy var introduction: () -> NotchModel.Greeting? = { [weak self] in self?.controller == nil ? nil : Welcome.introduction() }

    private static let frontKey = "notch.frontPet"
    /// Room round the largest shelf, for its ears and for the moment it swings
    /// a little too far while it grows.
    private static let margin: CGFloat = 24

    init(controller: PetAgentsController) {
        self.controller = controller
        model = NotchModel(geometry: NotchGeometry(Self.preferredScreen(pinned: controller.pinnedScreenIndex)))
        super.init()
        wireActions()
    }

    /// The real thing for checks and films: with no app around it, past the edge
    /// of every display, and with no claim to the keyboard. Somebody may be at work
    /// in another app while they run.
    init(beyondDisplaysBy gap: CGFloat) {
        let away = (NSScreen.screens.map(\.frame.maxX).max() ?? 4_000) + gap
        model = NotchModel(geometry: NotchGeometry(screen: CGRect(x: away, y: 0, width: 1512, height: 982), safeTop: 32,
                                                   left: CGRect(x: away, y: 950, width: 663.5, height: 32),
                                                   right: CGRect(x: away + 848.5, y: 950, width: 663.5, height: 32), menuBar: 33))
        takesKeyboard = false
        super.init()
        wireActions()
        let g = model.geometry
        pointerLocation = { NSPoint(x: g.centreX, y: g.screen.maxY - 10) }
    }

    deinit { stop() }

    // MARK: - Starting

    func start() {
        guard monitors.isEmpty else { return }
        // Moves over other apps arrive through the global monitor, moves over
        // our own windows through the local one. Watching the pointer needs no
        // permission; only watching other apps' keys does.
        let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: moves) { [weak self] _ in self?.pointerMoved() },
            NSEvent.addLocalMonitorForEvents(matching: moves) { [weak self] e in self?.pointerMoved(); return e },
            NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                self?.clickedElsewhere()
            },
            NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
                self?.scrolled(e) == true ? nil : e
            },
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                self?.pressed(e) == true ? nil : e
            },
        ].compactMap { $0 }

        let centre = NotificationCenter.default
        func watch(_ name: Notification.Name, _ body: @escaping (Notification) -> Void) {
            observers.append(centre.addObserver(forName: name, object: nil, queue: .main, using: body))
        }
        watch(PetConversation.didChange) { [weak self] note in
            if let talk = note.object as? PetConversation { self?.noticed(talk) }
            self?.setNeedsRefresh()
        }
        watch(SessionWatcher.didChange) { [weak self] _ in
            SessionWatcher.shared.sessions.forEach { self?.noticed($0) }
            self?.setNeedsRefresh()
        }
        watch(ActivityStore.didChange) { [weak self] _ in self?.setNeedsRefresh() }
        watch(PlanMeter.didChange) { [weak self] _ in self?.setNeedsRefresh() }
        watch(PetLibrary.didChange) { [weak self] _ in
            SpriteCache.shared.prepare()
            self?.setNeedsRefresh()
        }
        watch(NSApplication.didChangeScreenParametersNotification) { [weak self] _ in self?.screensChanged() }
        watch(NotchSettings.didChange) { [weak self] _ in self?.settingsChanged() }
        settingsChanged()
        SpriteCache.shared.prepare()
        refresh()
    }

    private lazy var hotKey = HotKey { [weak self] in self?.toggle() }

    private func settingsChanged() {
        stages.timing.openDelay = NotchSettings.hoverDelay
        SessionWatcher.shared.start()
        if NotchSettings.usesShortcut { hotKey.enable() } else { hotKey.disable() }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        deadline?.invalidate()
        link?.invalidate()
        link = nil
        metronome?.invalidate()
        metronome = nil
        panel?.orderOut(nil)
    }

    /// The display with a camera housing, if there is one: that is where the
    /// shelf belongs. Otherwise the display with the menu bar.
    static func preferredScreen(pinned: Int) -> NSScreen {
        let all = NSScreen.screens
        if all.indices.contains(pinned) { return all[pinned] }
        return all.first { $0.safeAreaInsets.top > 0 } ?? all.first ?? NSScreen.main ?? NSScreen()
    }

    func screensChanged() {
        let geometry = NotchGeometry(Self.preferredScreen(pinned: controller?.pinnedScreenIndex ?? -1))
        guard geometry != model.geometry else { return }
        // A panel laid out for the old display would be in the wrong place.
        stages.dismiss()
        apply(animated: false)
        model.geometry = geometry
        panel?.setFrame(frame(for: geometry), display: false)
    }

    private func frame(for g: NotchGeometry) -> NSRect {
        let size = CGSize(width: min(NotchGeometry.expandedWidth + Self.margin * 2, g.screen.width),
                          height: g.topInset + g.tallest + Self.margin)
        return NSRect(x: (g.centreX - size.width / 2).rounded(), y: g.screen.maxY - size.height,
                      width: size.width, height: size.height)
    }

    private func makePanel() -> NotchPanel {
        let made = NotchPanel(contentRect: frame(for: model.geometry))
        let host = NotchHostingView(rootView: NotchRootView(model: model))
        host.sizingOptions = []
        host.safeAreaRegions = []
        made.contentView = host
        made.takesKeyboard = takesKeyboard
        made.onResignKey = { [weak self] in self?.updateHold() }
        panel = made
        return made
    }

    // MARK: - Opening and closing

    /// Open the full panel, for the shortcut, the menu, or a click elsewhere
    /// in the app that leads here.
    func open(pet slug: String? = nil, mode: NotchModel.Mode? = nil, showPet: Bool = false) {
        refresh()
        if let slug { model.bringToFront(slug); rememberFront() }
        if let mode { model.show(mode) }
        if showPet { model.openPet(true) }
        stages.expand()
        apply()
    }

    func toggle() {
        if stages.stage == .expanded { dismiss() } else { open() }
    }

    func dismiss() {
        stages.dismiss()
        apply()
    }

    private func now() -> TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// Bring the panel into line with `stages`, and set the one timer for
    /// whatever is due next.
    private func apply(animated: Bool = true) {
        let old = model.stage, new = stages.stage
        if new != old {
            if old == .hidden { appear() }
            if old == .expanded { leftPanel() }
            if new == .expanded { introduce() }
            if new == .hidden { giveBackKeyboard() }
            depart(for: model.perch(in: new, model.mode))
            catchUp()
            let flight = model.flight?.id
            let motion = new == .hidden || (new == .resting && old == .expanded) ? NotchMotion.close : NotchMotion.open
            let change = { self.model.stage = new }
            if animated {
                withAnimation(NotchMotion.pick(motion, reduceMotion: Self.reduceMotion)) { change() } completion: { [weak self] in
                    self?.land(flight)
                    self?.settled()
                }
            } else {
                change()
                settled()
            }
            if new == .expanded, takesKeyboard { panel?.makeKey() }
        }
        updateMouse()
        schedule()
    }

    /// Also takes the card away again if one of ours has been added since.
    private func introduce() {
        guard !model.isDemo, model.greeting == nil || model.greeting?.kind == .newPets else { return }
        model.greeting = introduction()
    }

    private var flights = 0

    /// Lift the front pet off its perch so it can run to the next one, with the
    /// run frames every sheet has. Call just before the change that moves it:
    /// it has to be drawn at the old spot to be seen leaving it.
    private func depart(for next: NotchModel.Perch?) {
        guard !Self.reduceMotion, panel?.isVisible == true, let here = model.perch, let next, next != here,
              let pet = model.front?.sprite else { return }
        flights += 1
        let id = flights
        model.flight = .init(id: id, pet: pet, state: next.x > here.x ? .runRight : .runLeft)
        // While it travels the pet is drawn nowhere else, so an animation that
        // never reports back must not be able to leave it missing.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9 * NotchMotion.slowdown) { [weak self] in self?.land(id) }
    }

    /// Draw what has changed so far. A view that is already waiting for an ordinary
    /// update would take the next change along with it, and jump instead of move.
    private func catchUp() { panel?.contentView?.layoutSubtreeIfNeeded() }

    private func land(_ id: Int?) {
        if let id, model.flight?.id == id { model.flight = nil }
    }

    /// A change of what the open panel shows.
    private func animate(to perch: NotchModel.Perch?, _ change: @escaping () -> Void) {
        guard model.stage == .expanded, panel?.isVisible == true else { return change() }
        depart(for: perch)
        catchUp()
        let flight = model.flight?.id
        withAnimation(NotchMotion.pick(NotchMotion.morph, reduceMotion: Self.reduceMotion), change) { [weak self] in
            self?.land(flight)
        }
    }

    private static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private func appear() {
        let panel = panel ?? makePanel()
        SessionWatcher.shared.look()
        refresh()
        if let pet = model.spokesPet {
            // What this pet may need in the next second.
            for state in [pet.status.sprite, .runRight, .runLeft] { SpriteCache.shared.request(slug: pet.sprite, state: state) }
        }
        panel.setFrame(frame(for: model.geometry), display: true)
        panel.orderFrontRegardless()
        // Draw the closed shelf before it starts to move, so the first frame
        // on screen is the notch and not a panel part-way open.
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
    }

    private func settled() {
        guard stages.stage == .hidden, model.stage == .hidden else { return }
        panel?.orderOut(nil)
        model.flight = nil
        SpriteCache.shared.trim()
        if model.notice != nil { model.notice = nil }
    }

    /// Closing takes a third of a second to draw. Anyone who presses Escape and
    /// starts typing in their editor should not lose those first letters.
    private func giveBackKeyboard() {
        guard let panel, panel.isKeyWindow else { return }
        panel.orderOut(nil)
        panel.orderFrontRegardless()
    }

    /// Seen is seen: once the panel closes, a finished pet goes back to ready.
    private func leftPanel() {
        guard !model.isDemo, let front = model.front else { return }
        if front.elsewhere == nil { PetConversation.of(front.id).acknowledge() } else { SessionWatcher.shared.acknowledge(front.id) }
    }

    private func schedule() {
        deadline?.invalidate()
        deadline = nil
        guard let due = stages.nextDeadline else { return }
        let timer = Timer(timeInterval: max(0.01, due - now()), repeats: false) { [weak self] _ in
            guard let self else { return }
            self.stages.advance(to: self.now())
            self.apply()
        }
        timer.tolerance = 0.03
        RunLoop.main.add(timer, forMode: .common)
        deadline = timer
    }

    // MARK: - Pointer

    func pointerMoved() {
        let point = pointerLocation(), g = model.geometry
        let zone = stages.stage == .hidden ? g.triggerZone : g.holdZone(for: model.shelfSize)
        let inside = zone?.contains(point) ?? false
        updateMouse()
        guard inside != stages.pointerInside else { return }
        stages.pointer(inside: inside, at: now())
        apply()
    }

    /// Clicks reach the shelf only where the shelf is drawn. The window itself
    /// is larger, and a transparent window still takes clicks, which is what
    /// used to block browser tabs under the notch.
    private func updateMouse() {
        guard let panel else { return }
        let g = model.geometry
        let takes = stages.stage != .hidden && g.rect(for: model.shelfSize).contains(pointerLocation())
        if panel.ignoresMouseEvents == takes { panel.ignoresMouseEvents = !takes }
    }

    private func clickedElsewhere() {
        guard stages.stage == .expanded else { return }
        dismiss()
    }

    /// Someone part-way through a message has every reason to push the pointer
    /// aside, so an unsent draft keeps the panel open.
    private func updateHold() {
        let typing = model.mode == .chat && !model.draft.isEmpty && panel?.isKeyWindow == true
        guard typing != stages.isHeld else { return }
        stages.isHeld = typing
        if !typing, !stages.pointerInside {
            // Letting go counts as leaving now, not whenever the pointer left.
            stages.pointer(inside: true, at: now())
            stages.pointer(inside: false, at: now())
        }
        schedule()
    }

    // MARK: - Trackpad

    /// Returns true if the event was used.
    private func scrolled(_ e: NSEvent) -> Bool {
        guard e.window === panel, stages.stage == .expanded, model.mode == .pets, model.pets.count > 1 else { return false }
        // The coasting macOS adds after your fingers lift. The row works out
        // where to land by itself, so using this as well would count it twice.
        guard e.momentumPhase.isEmpty else { return isOverCarousel(e) }
        let dx = e.scrollingDeltaX, dy = e.scrollingDeltaY
        guard e.hasPreciseScrollingDeltas else {
            // An ordinary wheel: one click, one pet.
            guard isOverCarousel(e) else { return false }
            wheelTravel += abs(dx) > abs(dy) ? dx : dy
            if abs(wheelTravel) >= 1 { step(wheelTravel < 0 ? 1 : -1); wheelTravel = 0 }
            return true
        }
        switch e.phase {
        case .began, .mayBegin:
            isSwiping = isOverCarousel(e)
            lastSwipeAt = e.timestamp
            return isSwiping
        case .changed:
            guard isSwiping else { return false }
            let before = model.selection
            model.move { $0.drag(points: dx, dt: e.timestamp - lastSwipeAt) }
            lastSwipeAt = e.timestamp
            // Felt only while your fingers are on the trackpad, which is the
            // only time macOS can play it.
            if model.selection != before {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
            return true
        case .ended, .cancelled:
            guard isSwiping else { return false }
            isSwiping = false
            model.move { $0.release(pausedFor: e.timestamp - self.lastSwipeAt) }
            startSettling()
            return true
        default:
            return isSwiping
        }
    }

    private func isOverCarousel(_ e: NSEvent) -> Bool {
        guard let panel else { return false }
        let fromTop = panel.frame.height - e.locationInWindow.y - model.geometry.topInset
        return fromTop < NotchModel.chromeHeight + NotchModel.rosterHeight
    }

    private func step(_ by: Int) {
        model.step(by)
    }

    /// Runs only while the row is moving, at whatever rate the display does.
    private func startSettling() {
        rememberFront()
        guard model.carousel.isMoving else { return }
        if Self.reduceMotion || panel?.isVisible != true { return settleCarousel() }
        guard link == nil, metronome == nil else { return }
        guard panel?.screen != nil else {
            metronome = Timer.scheduledTimer(withTimeInterval: 1.0 / 120, repeats: true) { [weak self] _ in self?.moveRow(by: 1.0 / 120 / NotchMotion.slowdown) }
            return
        }
        link = panel?.contentView?.displayLink(target: self, selector: #selector(tick(_:)))
        link?.add(to: .main, forMode: .common)
    }

    @objc private func tick(_ link: CADisplayLink) {
        moveRow(by: min(link.targetTimestamp - link.timestamp, 1.0 / 20))
    }

    private func moveRow(by seconds: TimeInterval) {
        model.move { $0.advance(seconds) }
        guard !model.carousel.isMoving else { return }
        link?.invalidate()
        link = nil
        metronome?.invalidate()
        metronome = nil
        rememberFront()
    }

    private func settleCarousel() {
        model.move { $0.finish() }
        rememberFront()
    }

    private func rememberFront() {
        guard !model.isDemo, let id = model.front?.id else { return }
        // Without the app around it this is a check or a film, and those leave
        // your settings alone.
        if controller != nil { UserDefaults.standard.set(id, forKey: Self.frontKey) }
        setNeedsRefresh()
    }

    // MARK: - Keyboard

    /// Returns true if the key was used.
    private func pressed(_ e: NSEvent) -> Bool {
        guard let panel, e.window === panel, stages.stage == .expanded else { return false }
        let flags = e.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags == .command {
            switch e.charactersIgnoringModifiers {
            case "1": model.show(.pets); return true
            case "2": model.show(.chat); return true
            case "3": model.show(.activity); return true
            case "[": step(-1); return true
            case "]": step(1); return true
            case ",": model.actions.settings(); return true
            case "w": dismiss(); return true
            case "n" where model.mode == .chat:
                if let front = model.front, front.elsewhere == nil { model.actions.newChat(front.id) }
                return true
            default: return false
            }
        }
        if e.keyCode == 53 { // Escape goes back one step at a time.
            if model.mode == .pets, model.isPetOpen { model.openPet(false) }
            else if model.mode != .pets { model.show(.pets) }
            else { dismiss() }
            return true
        }
        // Anything else belongs to whoever is typing.
        guard flags.isEmpty, model.mode == .pets, !(panel.firstResponder is NSText) else { return false }
        switch e.keyCode {
        case 123: step(-1); return true
        case 124: step(1); return true
        case 36, 49, 76: // Return, Space, Enter
            if model.isPetOpen { model.show(.chat) } else { model.openPet(true) }
            return true
        default: return false
        }
    }

    // MARK: - Content

    /// A reply can arrive as hundreds of small pieces. Twelve updates a second
    /// reads as smooth and costs a fraction of one per piece.
    private func setNeedsRefresh() {
        guard refreshWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.refreshWork = nil
            self?.refresh()
        }
        refreshWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    func refresh() {
        model.isDemo = NotchDemoData.isEnabled
        let front = model.front?.id ?? UserDefaults.standard.string(forKey: Self.frontKey)
        if model.isDemo {
            NotchDemoData.fill(model, front: front)
        } else {
            let out = Set((controller?.characters ?? []).filter { $0.placement != .notch }.map(\.petSlug))
            let installed = PetLibrary.shared.pets
            // A pet is in the notch or out on the desktop, never both, unless
            // it needs an answer: this is where answers are given.
            let here = installed.filter { !out.contains($0.slug) || !PetConversation.of($0.slug).pending.isEmpty }
            let elsewhere = SessionWatcher.shared.visible()
            model.setPets(here.map { NotchModel.pet(from: $0) } + elsewhere.map { NotchModel.pet(from: $0) }, front: front)
            model.awayCount = installed.count - here.count
            let names = Dictionary(uniqueKeysWithValues: installed.map { ($0.slug, $0.displayName) })
            set(\.rows, elsewhere.compactMap { NotchModel.row(from: $0) } + ActivityStore.shared.records.prefix(40).map { NotchModel.row(from: $0, names: names) })
            set(\.totals, ActivityStore.shared.totals())
            set(\.plan, PlanMeter.shared.claude)
            model.asks = installed.flatMap { pet in
                PetConversation.of(pet.slug).pending.map { NotchModel.Ask(pet: pet.slug, request: $0) }
            } + SessionWatcher.shared.held.map { NotchModel.Ask(pet: $0.session, request: $0.request) }
            loadLines()
        }
        updateHold()
    }

    private func loadLines() {
        let pet = model.front
        set(\.talk, .init(pet: pet?.id, lines: model.isDemo ? NotchDemoData.lines(for: pet)
            : pet.map { $0.elsewhere == nil ? NotchModel.lines(from: PetConversation.of($0.id)) : [] } ?? []))
    }

    /// Another pet is in front, and its card and words come one picture later.
    /// All of a pet at once is more than one picture has time for, and halfway
    /// between two pets there are no words to be seen.
    private func follow() {
        guard model.carousel.isMoving || isSwiping else { return loadLines() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60) { [weak self] in
            withAnimation(NotchMotion.morph) { self?.loadLines() }
        }
    }

    /// Assigning an equal value would still redraw everything that reads it.
    private func set<V: Equatable>(_ path: ReferenceWritableKeyPath<NotchModel, V>, _ value: V) {
        if model[keyPath: path] != value { model[keyPath: path] = value }
    }

    private func noticed(_ talk: PetConversation) {
        let isOut = controller?.characters.contains { $0.petSlug == talk.slug } == true
        noticed(talk.slug, talk.status, isSeen: isWatching(talk.slug), chimes: !isOut)
    }

    private func noticed(_ session: SessionWatcher.Session) {
        // Someone with that app in front of them needs no telling.
        let isInFront = session.host.map { $0.pid == NSWorkspace.shared.frontmostApplication?.processIdentifier } ?? false
        let isAsking = SessionWatcher.shared.held.contains { $0.session == session.id }
        if isInFront, !isAsking {
            let before = lastStatus.updateValue(session.status, forKey: session.id)
            if before != session.status { NotificationCenter.default.post(name: Self.attentionChanged, object: nil) }
        } else {
            noticed(session.id, session.status, isSeen: isWatching(session.id))
        }
    }

    /// Something changed. Decide whether that is worth opening the shelf for.
    private func noticed(_ id: String, _ status: PetStatus, isSeen: Bool, chimes: Bool = true) {
        let before = lastStatus[id] ?? .idle
        lastStatus[id] = status
        guard before != status, !model.isDemo else { return }
        switch status {
        case .needsYou:
            announce(id, status, for: 8)
            Chime.play(.attention)
        case .done, .failed:
            // Someone reading that pet's chat already knows.
            guard before == .working || before == .needsYou, !isSeen else { return }
            announce(id, status, for: 4)
            if chimes { Chime.play(.done) }
        default:
            // Answered or restarted: nothing left to announce.
            if model.notice?.pet == id {
                model.notice = nil
                stages.clearAlert(at: now())
                apply()
            }
        }
        NotificationCenter.default.post(name: Self.attentionChanged, object: nil)
    }

    /// Posted when the number of pets waiting for the user may have changed.
    static let attentionChanged = Notification.Name("NotchCommandCentre.attentionChanged")

    private func isWatching(_ slug: String) -> Bool {
        if stages.stage == .expanded, model.front?.id == slug { return true }
        return controller?.characters.first { $0.petSlug == slug }?.isIdleForPopover ?? false
    }

    func announce(_ id: String, _ status: PetStatus, for seconds: TimeInterval) {
        guard NotchSettings.opensForNews else { return }
        if let pet = model.pets.first(where: { $0.id == id }) { say("\(pet.name): \(status.label)") }
        guard stages.stage != .expanded else { return }
        model.notice = .init(pet: id, status: status)
        stages.alert(until: now() + seconds)
        apply()
    }

    /// For VoiceOver. Nothing happens if it is off.
    private func say(_ text: String) {
        guard let panel, NSWorkspace.shared.isVoiceOverEnabled else { return }
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    // MARK: - Actions

    private func wireActions() {
        model.actions.animate = { [weak self] perch, change in
            if let self { self.animate(to: perch, change) } else { change() }
        }
        model.actions.petSettings = { [weak self] slug in
            self?.dismiss()
            SettingsWindowController.shared.show(.pets, pet: slug)
        }
        model.actions.agentSettings = { [weak self] in
            self?.dismiss()
            SettingsWindowController.shared.show(.agents)
        }
        model.actions.addStarters = { [weak self] in
            guard let self else { return }
            let first = Welcome.starters[0], hasRow = !self.model.pets.isEmpty
            Welcome.moveIn { [weak self] new in
                new.forEach { self?.controller?.providerChanged(slug: $0) }
                self?.refresh()
            }
            self.model.endGreeting()
            self.refresh()
            if hasRow { self.model.select(id: first) } else { self.model.bringToFront(first) }
        }
        model.actions.introduced = { [weak self] in if self?.controller != nil { Welcome.introduced() } }
        model.actions.send = { [weak self] slug, text in
            guard let self else { return }
            if self.model.isDemo { NotchDemoData.sent(text); self.refresh() } else { PetConversation.of(slug).send(text) }
        }
        model.actions.stop = { [weak self] slug in
            guard self?.model.isDemo == false else { return }
            PetConversation.of(slug).stop()
        }
        model.actions.goTo = { [weak self] id in
            self?.dismiss()
            SessionWatcher.shared.goTo(id)
        }
        model.actions.newChat = { [weak self] slug in
            guard self?.model.isDemo == false else { return }
            PetConversation.of(slug).startNew()
        }
        model.actions.decide = { [weak self] ask, decision in
            guard let self else { return }
            if self.model.isDemo { NotchDemoData.answered(); self.refresh(); self.layoutChanged() }
            else if SessionWatcher.shared.held.contains(where: { $0.request.id == ask.request.id }) {
                SessionWatcher.shared.answer(ask.request.id, decision)
            } else { PetConversation.of(ask.pet).answer(ask.request.id, decision) }
        }
        model.actions.fix = { remedy in
            if case .signIn(let provider) = remedy { SignIn.start(provider) }
        }
        model.actions.addPet = { [weak self] in self?.dismiss(); AddPetWindowController.shared.show() }
        model.actions.settings = { [weak self] in self?.dismiss(); SettingsWindowController.shared.show() }
        model.actions.quit = { NSApp.terminate(nil) }
        model.actions.dismiss = { [weak self] in self?.dismiss() }
        model.actions.expand = { [weak self] in
            guard let self else { return }
            // The pet that was speaking is the one to open on.
            if let id = self.model.spokesPet?.id { self.model.bringToFront(id) }
            if self.model.notice != nil || self.model.frontAsk != nil { self.model.show(.pets); self.model.openPet(true) }
            self.rememberFront()
            self.stages.click()
            self.apply()
        }
        model.actions.layoutChanged = { [weak self] in self?.layoutChanged() }
        model.actions.carouselMoved = { [weak self] in self?.startSettling() }
        model.actions.frontChanged = { [weak self] in
            self?.follow()
            if self?.stages.stage == .expanded, let pet = self?.model.front { self?.say("\(pet.name), \(pet.status.label)") }
        }
        model.actions.callHome = { [weak self] in
            self?.controller?.callEveryoneHome()
            self?.refresh()
        }
        model.actions.draftChanged = { [weak self] in self?.updateHold() }
    }

    private func layoutChanged() {
        refresh()
        updateMouse()
        // The panel may have shrunk away from a pointer that has not moved.
        pointerMoved()
    }
}

// MARK: - Panel

/// Takes the keyboard without bringing this app to the front, the way
/// Spotlight does, so opening the notch never disturbs the window behind it.
final class NotchPanel: NSPanel {
    var onResignKey: () -> Void = {}
    var takesKeyboard = true

    init(contentRect: NSRect) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        // Above the menu bar, or the top of the shelf would be hidden by it.
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isMovable = false
        hidesOnDeactivate = false
        animationBehavior = .none
        ignoresMouseEvents = true
        acceptsMouseMovedEvents = true
        appearance = NSAppearance(named: .darkAqua)
        title = "Mini Pet Agents"
    }

    override var canBecomeKey: Bool { takesKeyboard }
    override var canBecomeMain: Bool { false }

    /// AppKit would otherwise push the window down out of the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    override func resignKey() {
        super.resignKey()
        onResignKey()
    }
}

final class NotchHostingView: NSHostingView<NotchRootView> {
    /// The first click should press the button, not just wake the window.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Without a tracking area an app in the background gets no pointer moves
    /// over its own window.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { $0.userInfo?["notch"] != nil }.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: ["notch": true]))
    }
}

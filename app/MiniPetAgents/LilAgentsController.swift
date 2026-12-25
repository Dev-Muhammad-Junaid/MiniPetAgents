import AppKit

/// Drives the per-frame tick for every spawned pet, knows where the Dock is,
/// and dispatches placement work to each pet's `PlacementStrategy`.
final class PetAgentsController {
    var characters: [WalkerCharacter] = []
    /// One per spawned character. Owns the autonomous mood loop.
    private var planners: [String: BehaviorPlanner] = [:]
    /// Moves the pets on the desktop, in time with the display.
    private var link: CADisplayLink?
    /// Last computed dock geometry, exposed for `WalkerCharacter.handleDragRelease`
    /// so a drop on the dock can resume walking from the dropped x.
    var lastDockX: CGFloat = 0
    var lastDockWidth: CGFloat = 0
    var debugWindow: NSWindow?
    /// The notch shelf. Created on start; it draws itself from the pets and
    /// the activity feed, so the controller only has to keep it fed.
    private(set) var notch: NotchCommandCentre?
    var pinnedScreenIndex: Int = -1
    private static let onboardingKey = "hasCompletedOnboarding"
    private var shiftFlagsLocalMonitor: Any?

    func start() {
        // Re-spawn pets that were toggled "spawned" in a previous launch.
        for pet in PetLibrary.shared.pets where pet.isSpawned {
            spawn(pet: pet)
        }

        setupDebugLine()
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)

        let centre = NotchCommandCentre(controller: self)
        notch = centre
        centre.start()

        NotificationCenter.default.addObserver(forName: PetLibrary.layoutPreferencesDidChange,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.applyLayoutPreferences()
        }

        if !UserDefaults.standard.bool(forKey: Self.onboardingKey) {
            triggerOnboarding()
        }

        NotificationCenter.default.addObserver(forName: PetLibrary.didChange,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.handleLibraryChanged()
        }

        shiftFlagsLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.refreshRepositionCursorsAfterFlagsChanged()
            return event
        }
    }

    // MARK: - Spawning

    func spawn(pet: InstalledPet) {
        if characters.contains(where: { $0.petSlug == pet.slug }) { return }
        // Our own pets are drawn as they move and need no pictures.
        let char = WalkerCharacter(petSlug: pet.slug, petPack: LivePet.of(pet.slug) == nil ? pet.loadPack() : nil)
        char.controller = self
        char.placement = pet.placement
        char.providerOverride = pet.providerOverride
        // Of a few places on the Dock, the one with most room around it.
        let taken = characters.map(\.positionProgress)
        func room(_ at: CGFloat) -> CGFloat { taken.map { abs($0 - at) }.min() ?? 1 }
        char.positionProgress = (0..<8).map { _ in CGFloat.random(in: 0.08...0.92) }.max { room($0) < room($1) } ?? 0.5
        char.pauseEndTime = CACurrentMediaTime() + Double.random(in: 0.5...3.5)
        char.setup()
        if char.placement == .notch { char.window?.orderOut(nil) }
        characters.append(char)
        planners[char.petSlug] = BehaviorPlanner(pet: char)
        updateTicking()
    }

    func despawn(slug: String) {
        guard let idx = characters.firstIndex(where: { $0.petSlug == slug }) else { return }
        let char = characters[idx]
        char.popoverWindow?.orderOut(nil)
        char.thinkingBubbleWindow?.orderOut(nil)
        char.window?.orderOut(nil)
        characters.remove(at: idx)
        planners.removeValue(forKey: slug)
        // Free the decoded sprite sheet — next spawn will reload from disk
        // (now PNG-cached after first decode).
        PetLibrary.shared.pet(slug: slug)?.releasePack()
        updateTicking()
    }

    // MARK: - Moving house

    /// Send a pet to the desktop, or bring it back to the notch.
    func move(slug: String, to place: PlacementMode) {
        guard let pet = PetLibrary.shared.pet(slug: slug) else { return }
        // Coming in, a pet keeps its place on the desktop for next time.
        if place != .notch { pet.placement = place }
        pet.isSpawned = place != .notch
        if place == .notch { despawn(slug: slug) }
        else if characters.contains(where: { $0.petSlug == slug }) { refreshPet(slug: slug) }
        else { spawn(pet: pet) }
        notch?.refresh()
    }

    func callEveryoneHome() {
        characters.map(\.petSlug).forEach { move(slug: $0, to: .notch) }
    }

    /// The pet's agent changed, so its old session and chat window are stale.
    func providerChanged(slug: String) {
        PetConversation.of(slug).reset()
        guard let char = characters.first(where: { $0.petSlug == slug }) else { return }
        char.providerOverride = PetLibrary.preferredProvider(for: slug)
        char.popoverWindow?.orderOut(nil)
        char.popoverWindow = nil
        char.terminalView = nil
    }

    /// The agent used by every pet that has not been given one of its own.
    func defaultProviderChanged() {
        PetLibrary.shared.pets.filter { $0.providerOverride == nil }.forEach { providerChanged(slug: $0.slug) }
        notch?.refresh()
    }

    /// Restyle the chat windows of pets on the desktop, open ones included.
    func useChatStyle(_ theme: PopoverTheme) {
        PopoverTheme.current = theme
        for char in characters {
            let wasOpen = char.isIdleForPopover
            char.popoverWindow?.orderOut(nil)
            char.popoverWindow = nil
            char.terminalView = nil
            char.thinkingBubbleWindow = nil
            guard wasOpen else { continue }
            char.createPopoverWindow()
            if let session = char.session, !session.history.isEmpty { char.terminalView?.replayHistory(session.history) }
            char.updatePopoverPosition()
            char.popoverWindow?.orderFrontRegardless()
        }
    }

    /// Choose the display the notch and the pets use. -1 means automatic.
    func pin(_ index: Int) {
        pinnedScreenIndex = index
        notch?.screensChanged()
    }

    func refreshPet(slug: String) {
        guard let pet = PetLibrary.shared.pet(slug: slug),
              let char = characters.first(where: { $0.petSlug == slug }) else { return }
        char.placement = pet.placement
        char.providerOverride = pet.providerOverride
        char.applyDisplaySizeFromLibrary()
        // The per-tick loop only visits pets whose window is visible, so a pet
        // coming back out of the notch has to be re-shown here — its strategy
        // will never run again on its own.
        if pet.placement == .notch {
            char.window?.orderOut(nil)
        } else if char.window?.isVisible == false {
            char.window?.orderFrontRegardless()
        }
        updateTicking()
    }

    /// Re-apply size after prefs change.
    func applyLayoutPreferences() {
        for char in characters {
            char.applyDisplaySizeFromLibrary()
        }
    }

    /// A pet on the desktop talks from its own window, the rest from the notch.
    func openChat(slug: String) {
        if let char = characters.first(where: { $0.petSlug == slug }), char.placement != .notch {
            char.openPopover(multiWindow: false)
        } else {
            notch?.open(pet: slug, mode: .chat)
        }
    }

    /// Ask every pet the same thing. With pets on the desktop, only those.
    func broadcast(message: String) {
        let slugs = characters.isEmpty ? PetLibrary.shared.pets.map(\.slug) : characters.map(\.petSlug)
        slugs.forEach { PetConversation.of($0).send(message) }
    }

    func notifyTurnComplete(_ char: WalkerCharacter?) {
        guard let char = char else { return }
        let strat = PlacementStrategies.strategy(for: char.placement)
        strat.onTurnComplete(char)
    }

    private func handleLibraryChanged() {
        // Sync spawned set with library: despawn pets that were removed,
        // and ensure persisted spawns survive new pet installs.
        let validSlugs = Set(PetLibrary.shared.pets.map { $0.slug })
        for char in characters where !validSlugs.contains(char.petSlug) {
            despawn(slug: char.petSlug)
        }
    }

    // MARK: - Onboarding

    private func triggerOnboarding() {
        if PetLibrary.shared.pets.isEmpty {
            UserDefaults.standard.set(true, forKey: Self.onboardingKey)
            return Welcome.begin(on: notch)
        }
        guard let first = characters.first else { return }
        first.isOnboarding = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            first.currentPhrase = "hi!"
            first.showingCompletion = true
            first.completionBubbleExpiry = CACurrentMediaTime() + 600
            first.showBubble(text: "hi!", isCompletion: true)
            first.playCompletionSound()
        }
    }

    func completeOnboarding() {
        UserDefaults.standard.set(true, forKey: Self.onboardingKey)
        characters.forEach { $0.isOnboarding = false }
    }

    // MARK: - Debug

    private func setupDebugLine() {
        let win = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 100, height: 2),
                           styleMask: .borderless, backing: .buffered, defer: false)
        win.isOpaque = false
        win.backgroundColor = NSColor.red
        win.hasShadow = false
        win.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 10)
        win.ignoresMouseEvents = true
        win.collectionBehavior = [.canJoinAllSpaces, .stationary]
        win.orderOut(nil)
        debugWindow = win
    }

    private func updateDebugLine(dockX: CGFloat, dockWidth: CGFloat, dockTopY: CGFloat) {
        guard let win = debugWindow, win.isVisible else { return }
        win.setFrame(CGRect(x: dockX, y: dockTopY, width: dockWidth, height: 2), display: true)
    }

    // MARK: - Where the Dock is

    private var dock: (width: CGFloat, read: CFTimeInterval) = (0, -99)

    /// macOS does not say how wide the Dock is, so it is worked out from what is in
    /// it. That changes rarely, and reading it is too much work for every tick.
    private func dockWidth(at now: CFTimeInterval) -> CGFloat {
        if now - dock.read > 3 { dock = (Self.dockWidth(from: UserDefaults(suiteName: "com.apple.dock")), now) }
        return dock.width
    }

    static func dockWidth(from settings: UserDefaults?) -> CGFloat {
        func count(_ key: String) -> Int { settings?.array(forKey: key)?.count ?? 0 }
        // Neither of these is stored until somebody changes it.
        let tile = settings?.object(forKey: "tilesize") as? Double ?? 48, showsRecent = settings?.object(forKey: "show-recents") as? Bool ?? true
        let apps = count("persistent-apps"), others = count("persistent-others"), recent = showsRecent ? count("recent-apps") : 0
        let lines = (apps > 0 && others + recent > 0 ? 1 : 0) + (others > 0 && recent > 0 ? 1 : 0) + (recent > 0 ? 1 : 0)
        return max((CGFloat(tile) * 1.25 * CGFloat(apps + others + recent) + 12 * CGFloat(lines)) * 1.1, 240)
    }

    // MARK: - Display Link / Tick

    /// The tick moves pets around the desktop. With none out there it has
    /// nothing to do sixty times a second, so it does not run.
    private func updateTicking() {
        let isNeeded = characters.contains { $0.placement != .notch }
        guard isNeeded != (link != nil) else { return }
        link?.invalidate()
        link = nil
        guard isNeeded, let screen = activeScreen ?? NSScreen.screens.first else { return }
        link = screen.displayLink(target: self, selector: #selector(tick))
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link?.add(to: .main, forMode: .common)
    }

    /// The display it kept time with may be gone.
    @objc private func screensChanged() {
        link?.invalidate()
        link = nil
        updateTicking()
    }

    var activeScreen: NSScreen? {
        if pinnedScreenIndex >= 0, pinnedScreenIndex < NSScreen.screens.count {
            return NSScreen.screens[pinnedScreenIndex]
        }
        return NSScreen.screens.first(where: screenHasDock) ?? NSScreen.main
    }

    private func screenHasDock(_ screen: NSScreen) -> Bool {
        return screen.visibleFrame.origin.y > screen.frame.origin.y
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let screen = activeScreen else { return }
        // When this will be seen, so that steps are as even as the display's pictures.
        let now = link.targetTimestamp
        let dockX: CGFloat
        let dockWidth: CGFloat
        let dockTopY: CGFloat

        if screenHasDock(screen) {
            dockWidth = min(self.dockWidth(at: now), screen.frame.width)
            dockX = screen.frame.midX - dockWidth / 2
            dockTopY = screen.visibleFrame.origin.y
        } else {
            let margin: CGFloat = 40.0
            dockX = screen.frame.origin.x + margin
            dockWidth = screen.frame.width - margin * 2
            dockTopY = screen.frame.origin.y
        }

        updateDebugLine(dockX: dockX, dockWidth: dockWidth, dockTopY: dockTopY)
        lastDockX = dockX
        lastDockWidth = dockWidth

        let context = PlacementContext(
            screen: screen,
            dockX: dockX,
            dockWidth: dockWidth,
            dockTopY: dockTopY,
            hasDock: screenHasDock(screen),
            now: now
        )

        let activeChars = characters.filter { $0.window?.isVisible ?? false }

        // Assign stack slot indices so StackPlacement can position each pet.
        let leftStack  = activeChars.filter { $0.placement == .leftStack  }.sorted { $0.petSlug < $1.petSlug }
        let rightStack = activeChars.filter { $0.placement == .rightStack }.sorted { $0.petSlug < $1.petSlug }
        for (i, c) in leftStack.enumerated()  { c.stackIndex = i }
        for (i, c) in rightStack.enumerated() { c.stackIndex = i }

        // Tick the autonomous behavior planner for each pet. This sets sprite
        // state (idle/walk/sleep) and walkSpeedMultiplier per per-pet prefs;
        // placement strategies below execute the actual motion.
        for char in activeChars { planners[char.petSlug]?.tick(at: now) }

        for char in activeChars {
            // While the user is mid-drag, or in the post-drop cooldown, do not
            // overwrite the window origin from a placement strategy.
            if char.isShiftDraggingWindow || char.dragCooldownUntil > now {
                char.updateThinkingBubble()
                char.updatePopoverPosition()
                continue
            }
            // Ballistic throw: physics owns the window until the pet settles.
            if char.isBallistic {
                char.tickBallistic(now: now, context: context)
                continue
            }
            // Hover takes over: freeze motion, cycle sprite state. Skip the
            // placement strategy so the pet doesn't slide while waving.
            if char.isHovering {
                char.tickHover(now: now)
                char.updateThinkingBubble()
                continue
            }
            let strat = PlacementStrategies.strategy(for: char.placement)
            strat.update(char, context: context)
        }

        // Once everybody is where they belong, our own pets act on it.
        for char in activeChars { char.tickFigure() }

        // (Pets pass through each other on the dock — no greet-on-collision,
        //  no sibling separation.)

        let sorted = activeChars.sorted { $0.positionProgress < $1.positionProgress }
        for (i, char) in sorted.enumerated() {
            char.window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + i)
        }
    }

    /// So pet windows show open/closed hand when Shift is pressed/released without moving the mouse.
    private func refreshRepositionCursorsAfterFlagsChanged() {
        for char in characters {
            guard let win = char.window, win.isVisible else { continue }
            guard win.frame.contains(NSEvent.mouseLocation) else { continue }
            (win.contentView as? CharacterContentView)?.refreshRepositionCursor()
        }
    }

    deinit {
        link?.invalidate()
        if let shiftFlagsLocalMonitor {
            NSEvent.removeMonitor(shiftFlagsLocalMonitor)
        }
    }
}

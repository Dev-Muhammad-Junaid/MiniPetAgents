import AppKit

/// Where the camera housing is on a screen, and how large each state of the
/// shelf should be around it.
///
/// Plain arithmetic on rectangles, with no window and no view, so every rule
/// here can be tested without a display. Coordinates are AppKit's: global,
/// origin at the bottom left.
struct NotchGeometry: Equatable {
    /// What is at the top of this display.
    ///
    /// `notch` is a housing that hangs from the bezel, so the shelf can grow
    /// out of it. `island` is the free-standing cut-out on the MacBook Pros
    /// that shipped in November 2026. macOS runs its own Dynamic Island there,
    /// far above any window an app may create, and a window that overlaps it
    /// loses its clicks. So on those Macs the shelf hangs below it instead.
    enum Housing: String { case notch, island, none }

    let screen: CGRect
    let housing: Housing
    /// The part of the display the hardware covers. Nothing drawn there is
    /// visible. Nil on a display with no housing.
    let cutout: CGRect?
    /// Height of the menu bar band the shelf shares.
    let band: CGFloat

    static let defaultBand: CGFloat = 24
    static let expandedWidth: CGFloat = 760
    static let restingSide: CGFloat = 113
    static let restingWidthWithoutCutout: CGFloat = 300
    /// How far outside the shelf still counts as being on it.
    static let slop: CGFloat = 10

    init(screen: CGRect, safeTop: CGFloat, left: CGRect?, right: CGRect?, menuBar: CGFloat) {
        self.screen = screen
        if let left, let right, right.minX > left.maxX {
            // The auxiliary areas are the usable strips on either side, so the
            // housing is whatever is left between them. Reading the gap rather
            // than assuming a size is what lets a narrower island work too.
            let height = safeTop > 0 ? safeTop : max(left.height, right.height)
            cutout = CGRect(x: left.maxX, y: screen.maxY - height,
                            width: right.minX - left.maxX, height: height)
            band = max(height, menuBar, Self.defaultBand)
            // Apple offers no way to ask which kind it is. A notch is about
            // 185 by 32 points and the island about 59 by 40, so shape tells
            // them apart at any display scaling.
            housing = (right.minX - left.maxX) < height * 3 ? .island : .notch
        } else {
            cutout = nil
            housing = .none
            band = max(menuBar, Self.defaultBand)
        }
    }

    init(_ s: NSScreen) {
        // visibleFrame reaches the top of the screen when the menu bar is
        // hidden, so a hidden bar reads as 0 and the default takes over.
        self.init(screen: s.frame, safeTop: s.safeAreaInsets.top,
                  left: s.auxiliaryTopLeftArea, right: s.auxiliaryTopRightArea,
                  menuBar: s.frame.maxY - s.visibleFrame.maxY)
    }

    var centreX: CGFloat { cutout?.midX ?? screen.midX }

    /// Gap between the top of the screen and the shelf.
    var topInset: CGFloat { housing == .island ? band + 8 : 0 }
    /// Joined to the top edge, or floating below the island.
    var isFlush: Bool { housing != .island }
    /// The housing, when the shelf has to lay its content out around it.
    var obstacle: CGRect? { housing == .notch ? cutout : nil }

    /// Closed, the shelf is exactly the notch, so on a Mac that has one it
    /// disappears into the hardware instead of sitting on the menu bar.
    var hiddenSize: CGSize {
        obstacle.map { $0.size } ?? CGSize(width: 180, height: 0)
    }

    var restingSize: CGSize {
        CGSize(width: obstacle.map { $0.width + Self.restingSide * 2 } ?? Self.restingWidthWithoutCutout,
               height: housing == .notch ? band + 6 : max(38, band + 6))
    }

    /// The most the shelf may take. Whatever is in it has to fit in this, since
    /// a button beyond the edge can't be clicked.
    var tallest: CGFloat { min(574, screen.height * 0.85 - topInset) }

    func expandedSize(height: CGFloat) -> CGSize {
        CGSize(width: min(Self.expandedWidth, screen.width - 32), height: min(height, tallest))
    }

    /// The shelf's rectangle on screen for a size: centred on the housing and
    /// flush with the top edge, or just below the island.
    func rect(for size: CGSize) -> CGRect {
        CGRect(x: centreX - size.width / 2, y: screen.maxY - topInset - size.height,
               width: size.width, height: size.height)
    }

    /// Where resting the pointer opens the shelf. Only the housing itself, so
    /// pausing on a menu beside it never opens a panel over that menu. Nil on
    /// island Macs, where the pointer there belongs to the system's island:
    /// those open from the menu bar icon or the shortcut.
    var triggerZone: CGRect? {
        switch housing {
        case .island: return nil
        case .notch:  return obstacle.map { rect(for: $0.size).insetBy(dx: -4, dy: -2) }
        case .none:   return rect(for: CGSize(width: 180, height: band))
        }
    }

    /// Where the pointer can be without the shelf closing.
    func holdZone(for size: CGSize) -> CGRect {
        rect(for: size).insetBy(dx: -Self.slop, dy: -Self.slop)
    }

    /// The width free on each side of the housing inside a shelf of `width`,
    /// or nil when there is no housing to avoid.
    func sideWidth(in width: CGFloat) -> CGFloat? {
        obstacle.map { max(0, (width - $0.width) / 2) }
    }
}

// MARK: - Stages

/// Decides when the shelf opens and closes.
///
/// Time is passed in rather than read from a clock, so tests can replay a
/// pointer path in no time at all. Every hover bug so far came from this logic
/// being spread across timers and view geometry, where it could not be tested.
struct NotchStages: Equatable {
    enum Stage: Int, Equatable { case hidden, resting, expanded }

    struct Timing: Equatable {
        /// A full second. The shelf is over the menu bar, so anything shorter
        /// opens it when you were only passing by.
        var openDelay: TimeInterval = 1.0
        var restingGrace: TimeInterval = 0.45
        var expandedGrace: TimeInterval = 0.7
    }

    private(set) var stage: Stage = .hidden
    var timing = Timing()
    /// While true, moving the pointer away does not close the panel: someone
    /// typing a message has every reason to push the pointer aside.
    var isHeld = false {
        didSet { if isHeld { closeAt = nil } }
    }
    private(set) var pointerInside = false
    private var openAt: TimeInterval?
    private var closeAt: TimeInterval?
    /// The shelf opened itself to say something, and stays until this moment.
    private var alertUntil: TimeInterval?

    /// When `advance` next has something to do, or nil if nothing is pending.
    /// Lets the owner set one timer instead of polling.
    var nextDeadline: TimeInterval? {
        [openAt, closeAt, alertUntil == .infinity ? nil : alertUntil].compactMap { $0 }.min()
    }

    mutating func pointer(inside: Bool, at now: TimeInterval) {
        guard inside != pointerInside else { return }
        pointerInside = inside
        if inside {
            closeAt = nil
            if stage == .hidden { openAt = now + timing.openDelay }
        } else {
            openAt = nil
            guard stage != .hidden, !isHeld else { return }
            closeAt = now + (stage == .expanded ? timing.expandedGrace : timing.restingGrace)
        }
    }

    /// A click on the shelf.
    mutating func click() {
        guard stage != .expanded else { return }
        expand()
    }

    /// Open straight away: the keyboard shortcut, or the menu.
    mutating func expand() {
        openAt = nil
        closeAt = nil
        alertUntil = nil
        stage = .expanded
    }

    /// Escape, a click elsewhere, or the shortcut again.
    mutating func dismiss() {
        openAt = nil
        closeAt = nil
        alertUntil = nil
        isHeld = false
        stage = .hidden
        // The pointer may still be over the housing. Forgetting that would
        // reopen the shelf one second after it was dismissed.
    }

    /// Show the resting shelf without being asked, because a pet needs
    /// something or has finished. Never opens the full panel, and never
    /// interrupts one that is already open.
    mutating func alert(until: TimeInterval) {
        guard stage != .expanded else { return }
        stage = .resting
        openAt = nil
        closeAt = nil
        alertUntil = until
    }

    mutating func clearAlert(at now: TimeInterval) {
        guard alertUntil != nil else { return }
        alertUntil = nil
        if stage == .resting, !pointerInside { closeAt = now }
    }

    /// Apply anything that has come due. Returns true if the stage changed.
    @discardableResult
    mutating func advance(to now: TimeInterval) -> Bool {
        let before = stage
        if let t = openAt, now >= t {
            openAt = nil
            if pointerInside, stage == .hidden { stage = .resting }
        }
        if let t = alertUntil, now >= t {
            alertUntil = nil
            if stage == .resting, !pointerInside { stage = .hidden }
        }
        if let t = closeAt, now >= t {
            closeAt = nil
            if !pointerInside, !isHeld, alertUntil == nil { stage = .hidden }
        }
        return stage != before
    }
}

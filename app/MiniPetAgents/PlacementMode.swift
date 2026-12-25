import AppKit
import QuartzCore

/// Where on the screen a pet lives.
///
/// The drag-to-zone UX resolves a release point into one of these two zones:
/// dropping on the dock → `.dock`, anywhere else → `.freeRoam`.
enum PlacementMode: String, CaseIterable {
    case dock
    case freeRoam
    case leftStack
    case rightStack
    /// Lives in the notch shelf only. The pet has no window on the desktop —
    /// showing the same pet roaming the screen *and* sitting in the shelf is
    /// the same animal twice, which reads as a bug rather than two views.
    case notch

    var displayName: String {
        switch self {
        case .dock:       return "Dock"
        case .freeRoam:   return "Free Roam"
        case .leftStack:  return "Left Stack"
        case .rightStack: return "Right Stack"
        case .notch:      return "In the Notch"
        }
    }

    /// SF Symbol representing the placement mode.
    var symbolName: String {
        switch self {
        case .dock:       return "square.bottomhalf.filled"
        case .freeRoam:   return "arrow.up.left.and.arrow.down.right"
        case .leftStack:  return "sidebar.left"
        case .rightStack: return "sidebar.right"
        case .notch:      return "menubar.rectangle"
        }
    }
}

/// Geometry context fed into every per-tick placement update. Computed once
/// per controller tick so all pets share consistent screen state.
struct PlacementContext {
    let screen: NSScreen
    let dockX: CGFloat
    let dockWidth: CGFloat
    let dockTopY: CGFloat
    let hasDock: Bool
    let now: CFTimeInterval
}

/// Each placement mode implements a strategy. The strategy is stateless —
/// the per-pet state (walk progress, roam target) lives on `WalkerCharacter`.
protocol PlacementStrategy {
    func update(_ pet: WalkerCharacter, context: PlacementContext)
    /// Called when the AI session emits a turn-complete event. No-op for
    /// dock and free-roam (they're always visible).
    func onTurnComplete(_ pet: WalkerCharacter)
}

extension PlacementStrategy {
    func onTurnComplete(_ pet: WalkerCharacter) {}
}

enum PlacementStrategies {
    static func strategy(for mode: PlacementMode) -> PlacementStrategy {
        switch mode {
        case .dock:       return DockPlacement()
        case .freeRoam:   return FreeRoamPlacement()
        case .leftStack:  return StackPlacement(edge: .left)
        case .rightStack: return StackPlacement(edge: .right)
        case .notch:      return NotchPlacement()
        }
    }
}

// MARK: - Walking

/// A walk from one place to another. What counts is the ground covered, not the
/// time passed, so a pet can hurry, be held up or carry on without ever jumping.
struct Walk {
    let from: CGPoint, to: CGPoint
    private let length: CGFloat
    private var gone: CGFloat = 0, pace: CGFloat = 0

    init(from: CGPoint, to: CGPoint) {
        (self.from, self.to) = (from, to)
        length = hypot(to.x - from.x, to.y - from.y)
    }

    var isOver: Bool { gone >= length }
    var place: CGPoint {
        let share = length > 0 ? gone / length : 1
        return CGPoint(x: from.x + (to.x - from.x) * share, y: from.y + (to.y - from.y) * share)
    }

    /// `usual` is in points a second. It takes a third of a second to get there, and as long to stop at the end.
    mutating func step(_ time: CGFloat, pace usual: CGFloat) {
        let push = usual * 3
        pace += min(max(usual - pace, -push * time), push * time)
        pace = min(pace, (2 * push * (length - gone)).squareRoot() + 3)
        gone = min(gone + pace * time, length)
    }

    mutating func stop() { pace = 0 }
}

// MARK: - Notch

/// A pet that lives in the shelf has no presence on the desktop at all: its
/// window is ordered out and no motion runs for it. Everything the user sees
/// of it is drawn by the notch.
struct NotchPlacement: PlacementStrategy {
    func update(_ pet: WalkerCharacter, context ctx: PlacementContext) {
        pet.isWalking = false
        pet.isPaused = true
        if pet.window?.isVisible == true { pet.window.orderOut(nil) }
        pet.hideBubble()
    }
}

// MARK: - Dock (default — original LilAgents behavior)

struct DockPlacement: PlacementStrategy {
    func update(_ pet: WalkerCharacter, context ctx: PlacementContext) {
        pet.update(dockX: ctx.dockX, dockWidth: ctx.dockWidth, dockTopY: ctx.dockTopY, now: ctx.now)
    }
}

// MARK: - Free Roam

struct FreeRoamPlacement: PlacementStrategy {
    func update(_ pet: WalkerCharacter, context ctx: PlacementContext) {
        if pet.isIdleForPopover {
            pet.updatePopoverPosition()
            pet.updateThinkingBubble()
            return
        }
        if pet.isPaused, ctx.now >= pet.pauseEndTime {
            pet.startWalk(from: pet.window.frame.origin, to: somewhereNear(pet, on: ctx.screen))
        }
        if pet.isWalking {
            if pet.shouldHoldForActivity && pet.motionHoldStates.contains(pet.spriteState) {
                pet.holdWalk(at: ctx.now)
            } else {
                pet.window.setFrameOrigin(pet.walkOn(ctx.now))
                if pet.isWalkOver { pet.enterPause() }
            }
        }
        pet.updateThinkingBubble()
    }

    /// A stroll away, and never partly off the display.
    private func somewhereNear(_ pet: WalkerCharacter, on screen: NSScreen) -> CGPoint {
        let edge = screen.visibleFrame.insetBy(dx: 20, dy: 20), here = pet.window.frame.origin
        let way = CGFloat.random(in: 0..<(2 * .pi)), far = CGFloat.random(in: 150...420)
        func turned(_ at: CGFloat, by step: CGFloat, from low: CGFloat, to high: CGFloat) -> CGFloat {
            // Walks away from an edge it would run into.
            let there = at + step
            return min(max(there < low || there > high ? at - step : there, low), max(low, high))
        }
        return CGPoint(x: turned(here.x, by: far * cos(way), from: edge.minX, to: edge.maxX - pet.displayWidth),
                       y: turned(here.y, by: far * sin(way) * 0.6, from: edge.minY, to: edge.maxY - pet.displayHeight))
    }
}

// MARK: - Stack (vertical column on left or right screen edge)

struct StackPlacement: PlacementStrategy {
    enum Edge { case left, right }
    let edge: Edge

    private let margin:  CGFloat = 8
    private let spacing: CGFloat = 10
    /// Fraction of remaining distance covered each tick (60 Hz). 0.18 ≈ 0.23 s to travel.
    private let lerpFactor: CGFloat = 0.18
    /// Below this threshold the pet is considered "arrived" and snaps exactly.
    private let snapThreshold: CGFloat = 1.0

    func update(_ pet: WalkerCharacter, context ctx: PlacementContext) {
        let screen = ctx.screen
        let size   = pet.displayHeight

        let x: CGFloat = edge == .left
            ? screen.frame.minX + margin
            : screen.frame.maxX - size - margin

        // Target Y: stack upward from the bottom of the visible frame.
        let yBase   = screen.visibleFrame.minY + margin
        let targetY = yBase + CGFloat(pet.stackIndex) * (size + spacing)

        // --- Smooth repositioning ---
        if pet.stackCurrentY < -9000 {
            // First placement after spawning or mode-switch: snap immediately.
            pet.stackCurrentY = targetY
        } else {
            let diff = targetY - pet.stackCurrentY
            if abs(diff) > snapThreshold {
                // Lerp toward target and animate the walk sprite.
                pet.stackCurrentY += diff * lerpFactor
                if !pet.isIdleForPopover {
                    // Face the direction of motion and play the run cycle.
                    let runState: PetState = diff > 0 ? .runRight : .runLeft
                    pet.setSpriteState(runState, source: .ui)
                }
            } else {
                // Close enough — snap and return to idle.
                pet.stackCurrentY = targetY
                if !pet.isIdleForPopover {
                    pet.setSpriteState(.idle, source: .ui)
                }
            }
        }

        // Keep the pet stationary in X; suppress autonomous wandering.
        pet.isWalking = false
        if !pet.isIdleForPopover {
            pet.isPaused     = true
            pet.pauseEndTime = ctx.now + 9999
        }

        pet.window.setFrameOrigin(NSPoint(x: x, y: pet.stackCurrentY))

        if pet.isIdleForPopover { pet.updatePopoverPosition() }
        pet.updateThinkingBubble()
    }
}

import SwiftUI
import AppKit
import QuartzCore

/// Plays one row of a pet's sprite sheet.
///
/// The whole loop is handed to Core Animation once, as a keyframe animation
/// that steps between frames, and the window server plays it from there. The
/// app does no work per frame, which is what makes a shelf full of moving pets
/// affordable. Redrawing them from a timer was costing about 3% of a core
/// while nothing was even visible.
struct SpriteView: NSViewRepresentable {
    let slug: String
    let state: PetState
    /// Off for Reduce Motion, and for finished rows in the feed: movement in
    /// the feed always means something is still happening.
    var isPlaying = true

    func makeNSView(context: Context) -> SpriteLayerView { SpriteLayerView() }

    func updateNSView(_ view: SpriteLayerView, context: Context) {
        view.show(slug: slug, state: state, playing: isPlaying)
    }
}

final class SpriteLayerView: NSView {
    private let sprite = CALayer()
    private var shown: (slug: String, state: PetState, playing: Bool)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(sprite)
        sprite.contentsGravity = .resizeAspect
        sprite.magnificationFilter = .linear
        sprite.minificationFilter = .trilinear
        // Each cell is taller than it is wide. Aspect fit keeps the pet's
        // proportions; filling the square is what used to stretch it.
        sprite.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sprite.frame = bounds
        CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        sprite.contentsScale = window?.backingScaleFactor ?? 2
    }

    /// Clicks belong to the SwiftUI button around the pet.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(slug: String, state: PetState, playing: Bool) {
        if let shown, shown == (slug, state, playing) { return }
        shown = (slug, state, playing)
        guard let strip = SpriteCache.shared.strip(slug: slug, state: state) else {
            sprite.removeAllAnimations()
            sprite.contents = nil
            return
        }
        sprite.contents = strip.frames.first
        sprite.removeAnimation(forKey: "loop")
        guard playing, strip.frames.count > 1 else { return }
        let loop = CAKeyframeAnimation(keyPath: "contents")
        loop.values = strip.frames
        loop.calculationMode = .discrete
        // Discrete keyframes need one more time than there are values.
        loop.keyTimes = (0...strip.frames.count).map { NSNumber(value: Double($0) / Double(strip.frames.count)) }
        loop.duration = strip.duration
        loop.repeatCount = .infinity
        loop.isRemovedOnCompletion = false
        // Sprites change a few times a second. Saying so lets a ProMotion
        // display stay at a low refresh rate instead of running at 120 Hz.
        loop.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 30, preferred: 15)
        sprite.add(loop, forKey: "loop")
    }
}

/// Decoded frames, kept only for the rows on screen.
final class SpriteCache {
    static let shared = SpriteCache()

    struct Strip {
        let frames: [CGImage]
        let duration: CFTimeInterval
    }

    private var strips: [String: Strip] = [:]

    func strip(slug: String, state: PetState) -> Strip? {
        let key = "\(slug)/\(state.rawValue)"
        if let hit = strips[key] { return hit }
        guard let pack = PetLibrary.shared.pet(slug: slug)?.loadPack() else { return nil }
        // Fall back to idle for a pack that leaves a row out.
        let row = pack.frames[state].map { (state, $0) } ?? pack.frames[.idle].map { (.idle, $0) }
        guard let (used, images) = row else { return nil }
        let frames = images.compactMap { $0.cgImage(forProposedRect: nil, context: nil, hints: nil) }
        guard !frames.isEmpty else { return nil }
        let fps = max(1, pack.metadata.animations[used]?.fps ?? 8)
        let strip = Strip(frames: frames, duration: Double(frames.count) / fps)
        strips[key] = strip
        return strip
    }

    func forget(slug: String) {
        strips = strips.filter { !$0.key.hasPrefix(slug + "/") }
    }

    func removeAll() { strips.removeAll() }
}

// MARK: - The working ring

/// The ring around a pet: a quiet full circle, with a bright arc that turns
/// while the agent is working. The turning is also handed to the window server.
struct StatusRing: NSViewRepresentable {
    let tint: NSColor
    let isTurning: Bool
    var lineWidth: CGFloat = 2

    func makeNSView(context: Context) -> RingLayerView { RingLayerView() }

    func updateNSView(_ view: RingLayerView, context: Context) {
        view.update(tint: tint, turning: isTurning, lineWidth: lineWidth)
    }
}

final class RingLayerView: NSView {
    private let quiet = CAShapeLayer()
    private let arc = CAShapeLayer()
    private var turning = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for shape in [quiet, arc] {
            shape.fillColor = nil
            shape.lineCap = .round
            layer?.addSublayer(shape)
        }
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let side = min(bounds.width, bounds.height)
        let box = CGRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
        let inset = quiet.lineWidth / 2
        let path = CGPath(ellipseIn: CGRect(origin: .zero, size: box.size).insetBy(dx: inset, dy: inset), transform: nil)
        for shape in [quiet, arc] {
            shape.bounds = CGRect(origin: .zero, size: box.size)
            shape.position = CGPoint(x: box.midX, y: box.midY)
            shape.path = path
        }
        CATransaction.commit()
    }

    func update(tint: NSColor, turning: Bool, lineWidth: CGFloat) {
        quiet.lineWidth = lineWidth
        arc.lineWidth = lineWidth
        quiet.strokeColor = tint.withAlphaComponent(0.18).cgColor
        arc.strokeColor = tint.cgColor
        // The design's arc covers 26% of the circle.
        arc.strokeStart = 0
        arc.strokeEnd = 0.26
        arc.isHidden = !turning
        needsLayout = true
        guard turning != self.turning else { return }
        self.turning = turning
        arc.removeAnimation(forKey: "turn")
        guard turning else { return }
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = 0
        turn.toValue = -2 * Double.pi
        turn.duration = 2.6
        turn.repeatCount = .infinity
        turn.isRemovedOnCompletion = false
        arc.add(turn, forKey: "turn")
    }
}

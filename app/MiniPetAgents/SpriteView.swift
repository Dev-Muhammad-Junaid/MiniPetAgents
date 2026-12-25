import SwiftUI
import AppKit
import QuartzCore

/// A pet, doing something. Our own pets are drawn live, by `PuppetFigure`. Pets
/// from petdex play a row of their sprite sheet.
///
/// The whole loop of a sheet is handed to Core Animation once, as a keyframe animation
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

    /// Whatever it is offered. Without this SwiftUI asks AppKit to work out an
    /// intrinsic size, on every layout, for a view that has none.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SpriteLayerView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }

    func updateNSView(_ view: SpriteLayerView, context: Context) {
        view.show(slug: slug, state: state, playing: isPlaying && !context.environment.accessibilityReduceMotion)
    }
}

final class SpriteLayerView: NSView {
    private let sprite = CALayer()
    private var figure: PuppetFigure?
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
        figure?.settle(in: bounds)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        sprite.contentsScale = window?.backingScaleFactor ?? 2
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if figure != nil { PuppetStage.shared.wake() }
    }

    /// Clicks belong to the SwiftUI button around the pet.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(slug: String, state: PetState, playing: Bool) {
        if let shown, shown == (slug, state, playing) { return }
        if shown?.slug != slug {
            sprite.removeAllAnimations()
            sprite.contents = nil
            figure?.layer.removeFromSuperlayer()
            figure = nil
        }
        shown = (slug, state, playing)
        if let who = LivePet.of(slug) { return perform(who, Act(state)) }
        if let strip = SpriteCache.shared.strip(slug: slug, state: state) { return play(strip, playing) }
        // Whatever the pet was doing stays on screen until the new row is
        // ready, so it never blinks out between two actions. One that has only
        // just appeared rests until then.
        if sprite.contents == nil, let rest = SpriteCache.shared.strip(slug: slug, state: .idle) { play(rest, playing) }
        SpriteCache.shared.request(slug: slug, state: state) { [weak self] in
            guard let self, let shown = self.shown, shown == (slug, state, playing),
                  let strip = SpriteCache.shared.strip(slug: slug, state: state) else { return }
            self.play(strip, playing)
        }
    }

    private func perform(_ who: LivePet, _ act: Act) {
        guard let shown else { return }
        if let figure {
            figure.isPlaying = shown.playing
            figure.perform(act)
        } else {
            let new = PuppetFigure(who, slug: shown.slug, doing: act, isPlaying: shown.playing)
            layer?.addSublayer(new.layer)
            figure = new
            needsLayout = true
        }
    }

    private func play(_ strip: SpriteCache.Strip, _ playing: Bool) {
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
        // Every copy of a pet reads the same clock, so when one view hands it
        // to another the two are on the same frame.
        loop.timeOffset = CACurrentMediaTime().truncatingRemainder(dividingBy: strip.duration)
        // Sprites change a few times a second. Saying so lets a ProMotion
        // display stay at a low refresh rate instead of running at 120 Hz.
        let rate = Float(min(30, max(12, (Double(strip.frames.count) / strip.duration).rounded())))
        loop.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 30, preferred: rate)
        sprite.add(loop, forKey: "loop")
    }
}

/// Decoded rows, shared by every view that shows the same pet. Used only on
/// the main thread; the decoding itself happens elsewhere.
final class SpriteCache {
    static let shared = SpriteCache()

    struct Strip {
        let frames: [CGImage]
        let duration: CFTimeInterval
    }

    private var strips: [String: Strip] = [:]
    private var waiting: [String: [() -> Void]] = [:]
    private let queue = DispatchQueue(label: "com.minipetagents.sprites", qos: .userInitiated)

    private func key(_ slug: String, _ state: PetState) -> String { "\(slug)/\(state.rawValue)" }

    func strip(slug: String, state: PetState) -> Strip? { strips[key(slug, state)] }

    /// Decode a row in the background, then call back on the main thread.
    func request(slug: String, state: PetState, _ done: @escaping () -> Void = {}) {
        let k = key(slug, state)
        guard strips[k] == nil, LivePet.of(slug) == nil else { return done() }
        guard let folder = PetLibrary.shared.pet(slug: slug)?.folderURL ?? Welcome.folder(of: slug) ?? Petdex.folder(ofPreview: slug) else { return }
        waiting[k, default: []].append(done)
        guard waiting[k]?.count == 1 else { return }
        queue.async { [weak self] in
            // A pack may leave a row out. Idle is the one every pack has.
            let found = PetPack.rows([state], from: folder)[state] ?? PetPack.rows([.idle], from: folder)[.idle]
            DispatchQueue.main.async {
                guard let self else { return }
                if let found {
                    self.strips[k] = Strip(frames: found.frames, duration: Double(found.frames.count) / max(1, found.fps))
                }
                self.waiting.removeValue(forKey: k)?.forEach { $0() }
            }
        }
    }

    /// Have every pet's resting row ready before the shelf is first opened.
    func prepare() {
        PetLibrary.shared.pets.forEach { request(slug: $0.slug, state: .idle) }
    }

    /// Keep only the resting rows once the shelf is closed.
    func trim() {
        strips = strips.filter { $0.key.hasSuffix("/" + PetState.idle.rawValue) }
    }

    func forget(slug: String) {
        strips = strips.filter { !$0.key.hasPrefix(slug + "/") }
    }

    /// Pets that were only looked at.
    func forgetPreviews() {
        strips = strips.filter { !$0.key.hasPrefix(Petdex.previewPrefix) }
    }

    /// Decode now and wait for it, for snapshots and tests.
    func loadNow(slug: String, states: [PetState]) {
        guard LivePet.of(slug) == nil, let folder = PetLibrary.shared.pet(slug: slug)?.folderURL else { return }
        for (state, row) in PetPack.rows(states, from: folder) {
            strips[key(slug, state)] = Strip(frames: row.frames, duration: Double(row.frames.count) / max(1, row.fps))
        }
    }
}

// MARK: - The working ring

/// The ring around a pet: a quiet full circle, with a bright arc that turns
/// while the agent is working. The turning is also handed to the window server.
struct StatusRing: NSViewRepresentable {
    let tint: NSColor
    let isTurning: Bool
    var lineWidth: CGFloat = 2

    func makeNSView(context: Context) -> RingLayerView { RingLayerView() }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: RingLayerView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }

    func updateNSView(_ view: RingLayerView, context: Context) {
        // With Reduce Motion the arc stands still as a brighter ring instead.
        let still = context.environment.accessibilityReduceMotion
        view.update(tint: tint, turning: isTurning && !still, lineWidth: lineWidth, emphasis: isTurning && still)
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

    func update(tint: NSColor, turning: Bool, lineWidth: CGFloat, emphasis: Bool = false) {
        quiet.lineWidth = lineWidth
        arc.lineWidth = lineWidth
        quiet.strokeColor = tint.withAlphaComponent(emphasis ? 0.7 : 0.18).cgColor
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

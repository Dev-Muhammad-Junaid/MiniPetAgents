import AppKit
import QuartzCore

// Puts puppets on screen: which pets are drawn live, what they are asked to do,
// and one clock that moves them all.

// MARK: - Who is drawn live

extension LivePet {
    private static var known: [String: LivePet?] = [:]

    /// The pet drawn live under this name. Our own say so in pet.json, so somebody
    /// else's pet that happens to be called Pip keeps its own pictures.
    static func of(_ slug: String) -> LivePet? {
        if let found = known[slug] { return found }
        guard PuppetRenderer.shared != nil else { return nil }
        let folder = PetLibrary.shared.pet(slug: slug)?.folderURL ?? Welcome.folder(of: slug)
        let found = folder.flatMap(LivePet.init(folder:))
        known[slug] = .some(found)
        return found
    }

    init?(folder: URL) {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("pet.json")),
              let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = info["live"] as? String else { return nil }
        self.init(name: name)
    }

    /// Look again, after pets were added or removed.
    static func forget() { known = [:] }
}

extension PuppetRenderer {
    /// Nil on a Mac that can't draw them. Every pet then falls back to its sheet of pictures.
    static let shared: PuppetRenderer? = {
        guard let device = MTLCreateSystemDefaultDevice(), let file = Bundle.main.url(forResource: "Pets", withExtension: "msl"),
              let source = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        do { return try PuppetRenderer(source: source, device: device) } catch {
            NSLog("Pets.msl does not compile: \(error)")
            return nil
        }
    }()

    /// Get it ready before anybody needs it. The very first time takes a third of a second.
    static func warmUp() { DispatchQueue.global(qos: .userInitiated).async { _ = shared } }
}

extension Act {
    /// The rows of a sprite sheet, as acts.
    init(_ state: PetState) {
        switch state {
        case .idle: self = .rest
        case .running: self = .work
        case .waiting: self = .ask
        case .review: self = .done
        case .failed: self = .fail
        case .waving: self = .wave
        case .jumping: self = .hop
        case .runRight: self = .walk(1)
        case .runLeft: self = .walk(-1)
        }
    }
}

// MARK: - A puppet on show

/// Whoever owns one puts `layer` where it belongs and says what the pet should do.
final class PuppetFigure {
    let layer = CAMetalLayer()
    let slug: String
    private(set) var puppet: Puppet
    private let fit: PetFit
    /// Off for Reduce Motion, and for what is over: one picture, no movement.
    var isPlaying: Bool { didSet { if isPlaying != oldValue { isDue = true; PuppetStage.shared.wake() } } }
    /// A soft shadow on the ground, for pets that stand on the desktop.
    var shadow: Float = 0

    private var height: CGFloat = 0
    private var before: (time: CFTimeInterval, centre: CGPoint)?
    private var drawn: CFTimeInterval = 0
    private var isDue = true
    private var wanted: (pixels: CGFloat, since: CFTimeInterval) = (0, 0)
    private lazy var print = CALayer()

    init(_ who: LivePet, slug: String, doing act: Act, fit: PetFit = .snug, isPlaying: Bool = true) {
        self.slug = slug; self.fit = fit; self.isPlaying = isPlaying
        puppet = PuppetStage.shared.understudy(for: slug, who, doing: act)
        layer.device = PuppetRenderer.shared?.device
        layer.pixelFormat = PuppetRenderer.format
        layer.colorspace = PuppetRenderer.colors
        layer.framebufferOnly = true
        layer.isOpaque = false
        layer.contentsGravity = .resize
        let quiet = NSNull()
        layer.actions = ["contents": quiet, "bounds": quiet, "position": quiet, "hidden": quiet, "opacity": quiet, "sublayers": quiet]
        puppet.perform(act)
        PuppetStage.shared.enter(self)
    }

    func perform(_ act: Act) {
        guard puppet.act != act, !(act == .rest && puppet.act == .sleep) else { return }
        PuppetStage.shared.note(slug, does: act)
        puppet.perform(act)
        isDue = true
        PuppetStage.shared.wake()
    }

    /// A knock from outside, in body units a second.
    func knock(_ x: CGFloat, _ y: CGFloat) { puppet.knock(Float(x), Float(y)) }

    /// The space the pet gets, in the coordinates of the layer around it.
    func settle(in place: CGRect) {
        let margin = fit.margin(place.height), frame = place.insetBy(dx: -margin, dy: -margin)
        guard frame != layer.frame else { return }
        height = place.height
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.frame = frame
        CATransaction.commit()
        isDue = true
        if drawn == 0, place.height > 0 { drawAtOnce() }
        PuppetStage.shared.wake()
    }

    /// Whether a point of the space, from its lower left corner, is on the pet and not beside it.
    func covers(_ point: CGPoint, in size: CGSize) -> Bool {
        let unit = size.height / fit.units, p = puppet.pose
        let x = (point.x - size.width / 2) / unit - CGFloat(p.moveX), y = (point.y - fit.ground * size.height) / unit - 0.90 - CGFloat(p.moveY)
        return pow(abs(x) / (0.92 * CGFloat(p.wide)), 2.6) + pow(abs(y) / 0.98, 2.6) < 1
    }

    // MARK: Drawing

    /// Pictures a second. A calm pet is drawn half as often as one that moves.
    var rate: Float {
        let full: Float = !isPlaying || puppet.act == .sleep ? 20 : puppet.act.isLively || puppet.isMoving ? 60 : 30
        return PuppetStage.shared.isSparing ? max(full / 2, 15) : full
    }

    /// The view this is in, if anybody can see it.
    private var home: NSView? {
        var at: CALayer? = layer.superlayer
        while let here = at { if let view = here.delegate as? NSView { return view }; at = here.superlayer }
        return nil
    }

    var isOnShow: Bool {
        guard height > 0, let view = home, let window = view.window, window.isVisible, !view.isHiddenOrHasHiddenAncestor else { return false }
        return PuppetStage.shared.isFilming || PuppetStage.shared.drawsUnseen || window.occlusionState.contains(.visible)
    }

    /// Whether every layer around it lets it through. SwiftUI hides things by making them clear.
    private var isClear: Bool {
        var at: CALayer? = layer
        while let here = at { if here.opacity < 0.01 || here.isHidden { return true }; at = here.superlayer }
        return false
    }

    /// Where the pet is on the display, and how much of its size is left after everything that scales it.
    private var spot: (centre: CGPoint, scale: CGFloat)? {
        guard let window = home?.window, let content = window.contentView, let root = content.layer else { return nil }
        let box = layer.convert(layer.bounds, to: root)
        guard layer.bounds.width > 0, box.width.isFinite else { return nil }
        return (window.convertPoint(toScreen: content.convert(CGPoint(x: box.midX, y: box.midY), to: nil)), box.width / layer.bounds.width)
    }

    /// Move on to `now`. Gives back what has to be drawn, if anything.
    func advance(to now: CFTimeInterval, pointer: CGPoint?) -> PuppetStage.Shot? {
        guard let spot else { return nil }
        let isHidden = isClear
        guard now - drawn >= 0.97 / Double(rate) || isDue else { return nil }
        let dt = before.map { now - $0.time } ?? 1.0 / 60
        let unit = max(height * spot.scale / fit.units, 1)
        if isPlaying {
            var speed = CGVector.zero
            if let before, dt > 0 {
                let x = spot.centre.x - before.centre.x, y = spot.centre.y - before.centre.y
                if hypot(x, y) < 300 { speed = CGVector(dx: x / dt / unit, dy: y / dt / unit) }       // further than that it was put there
            }
            puppet.carried = SIMD2(Float(speed.dx), Float(speed.dy)) * 0.6
            look(from: spot.centre, at: pointer, size: height * spot.scale)
            var left = min(dt, 0.25)
            repeat { puppet.step(Float(min(left, 1.0 / 30))); left -= 1.0 / 30 } while left > 0.001
        } else if isDue {
            puppet.settleDown()
        }
        before = (now, spot.centre)
        PuppetStage.shared.remember(slug, puppet, at: now)
        guard !isHidden, isPlaying || isDue || wanted.pixels != layer.drawableSize.height else { drawn = now; return nil }
        isDue = false
        fitDrawable(to: spot.scale, at: now)
        drawn = now
        return shot(scale: spot.scale)
    }

    private func look(from centre: CGPoint, at pointer: CGPoint?, size: CGFloat) {
        // The one at the front of the notch stays awake. On the desktop a pet may doze off.
        let isStar = size > 70 && fit.spill > 0
        guard let pointer else { puppet.pointer = nil; puppet.isWanted = isStar; return }
        let x = pointer.x - centre.x, y = pointer.y - centre.y, far = hypot(x, y), reach = max(size * 2.6, 170)
        puppet.pointer = far < 460 ? SIMD2(Float(min(max(x / reach, -1), 1)), Float(min(max(y / reach, -1), 1))) : nil
        puppet.isWanted = isStar || far < max(size, 44)
    }

    private func shot(scale: CGFloat) -> PuppetStage.Shot {
        var pose = puppet.pose
        pose.shadow = shadow * (1 + min(pose.shadow, 0))
        return .init(layer: layer, pose: pose, fit: fit, height: height, room: layer.bounds.height, scale: scale)
    }

    /// As many pixels as the pet covers on the display. While its size changes that goes
    /// in steps, because every change needs new memory. Once it keeps still it is exact.
    private func fitDrawable(to scale: CGFloat, at now: CFTimeInterval) {
        let density = home?.window?.backingScaleFactor ?? 2, need = (layer.bounds.height * density * scale).rounded(), have = layer.drawableSize.height
        if abs(need - wanted.pixels) > 1 { wanted = (need, now) }
        var tall = have
        if now - wanted.since > 0.25 || drawn == 0 { tall = need } else if need > have * 1.02 || need < have * 0.55 { tall = (need * 1.12 / 16).rounded(.up) * 16 }
        tall = min(max(tall, 16), 2048)
        guard tall != have else { return }
        layer.contentsScale = density
        layer.drawableSize = CGSize(width: (tall * layer.bounds.width / layer.bounds.height).rounded(), height: tall)
    }

    /// The first picture appears together with the view, not a moment later.
    private func drawAtOnce() {
        guard !PuppetStage.shared.isFilming, let stage = PuppetRenderer.shared, home?.window != nil else { return }
        let scale = spot?.scale ?? 1
        fitDrawable(to: scale, at: CACurrentMediaTime())
        layer.presentsWithTransaction = true
        defer { layer.presentsWithTransaction = false }
        guard let sheet = layer.nextDrawable(), let work = stage.queue.makeCommandBuffer() else { return }
        stage.draw(shot(scale: scale).pose(for: sheet.texture), into: sheet.texture, with: work)
        work.commit()
        work.waitUntilScheduled()
        sheet.present()
    }

    /// For films and snapshots, which copy layers and can't see what the graphics card shows.
    func develop(to now: CFTimeInterval) {
        guard isOnShow, let spot, height > 0 else { return }
        if isPlaying {
            var left = min(max(now - (before?.time ?? now), 0), 4)
            puppet.carried = .zero
            if let before, left > 0 {
                let unit = max(height * spot.scale / fit.units, 1), x = spot.centre.x - before.centre.x, y = spot.centre.y - before.centre.y
                if hypot(x, y) < 300 { puppet.carried = SIMD2(Float(x / left / unit), Float(y / left / unit)) * 0.6 }
            }
            look(from: spot.centre, at: PuppetStage.shared.filmPointer?(), size: height * spot.scale)
            while left > 0.0005 { puppet.step(Float(min(left, 1.0 / 60))); left -= 1.0 / 60 }
        } else { puppet.settleDown() }
        before = (now, spot.centre)
        PuppetStage.shared.remember(slug, puppet, at: now)
        guard !isClear else { return }
        let size = CGSize(width: (layer.bounds.width * 2).rounded(), height: (layer.bounds.height * 2).rounded())
        let shot = shot(scale: spot.scale)
        if print.superlayer == nil { layer.addSublayer(print) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        print.frame = layer.bounds
        print.contents = PuppetRenderer.shared?.picture(shot.pose(width: size.width, height: size.height))
        CATransaction.commit()
    }
}

// MARK: - The stage

/// One clock for every puppet. It stops when nobody can see any of them.
final class PuppetStage: NSObject {
    static let shared = PuppetStage()

    /// One picture to draw, which can be done on any thread.
    struct Shot {
        let layer: CAMetalLayer
        let pose: Pose
        let fit: PetFit
        /// How high the pet's space and the whole picture are in points, and what they are scaled by on the display.
        let height: CGFloat, room: CGFloat, scale: CGFloat

        func pose(width: CGFloat, height tall: CGFloat) -> Pose {
            fit.pose(pose, height: height, margin: fit.margin(height), in: CGSize(width: width, height: tall), scale: tall / max(room, 1), seen: height * scale)
        }
        func pose(for texture: MTLTexture) -> Pose { pose(width: CGFloat(texture.width), height: CGFloat(texture.height)) }
    }

    /// In Low Power Mode everybody is drawn half as often.
    private(set) var isSparing = ProcessInfo.processInfo.isLowPowerModeEnabled
    /// Set while filming: pictures are made when they are asked for, by `develop`.
    var isFilming = false
    /// Set while measuring, when the panel is beyond the edge of the display.
    var drawsUnseen = false
    /// Where the pointer is in a film. The real one may be busy elsewhere.
    var filmPointer: (() -> CGPoint?)?

    private let figures = NSHashTable<PuppetFigure>.weakObjects()
    private var link: CADisplayLink?
    private var idleTicks = 0
    private let desk = DispatchQueue(label: "com.minipetagents.puppets", qos: .userInteractive)
    private let turn = DispatchSemaphore(value: 1)
    private var lastSeen: [String: (puppet: Puppet, time: CFTimeInterval)] = [:]
    private var busyUntil: [String: CFTimeInterval] = [:]
    private var pointer: (at: CGPoint, moved: CFTimeInterval) = (.zero, -99)
    private let started = CACurrentMediaTime()

    private override init() {
        super.init()
        let centre = NotificationCenter.default
        centre.addObserver(self, selector: #selector(wake), name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        centre.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        centre.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in self?.isSparing = ProcessInfo.processInfo.isLowPowerModeEnabled }
    }

    func enter(_ figure: PuppetFigure) { figures.add(figure); wake() }

    /// The same pet may leave one place and appear in another, such as from the
    /// closed notch to the open one. It carries on from where it was.
    func understudy(for slug: String, _ who: LivePet, doing act: Act) -> Puppet {
        let now = CACurrentMediaTime()
        if let seen = lastSeen[slug], isFilming || now - seen.time < 0.6 { return seen.puppet }
        // Nobody has needed this one for ten minutes: it has dozed off.
        let isNapping = act == .rest && !isFilming && now - max(busyUntil[slug] ?? 0, started) > 600
        return Puppet(who, doing: isNapping ? .sleep : act, seed: isFilming ? UInt64(who.rawValue + 3) : UInt64(now * 1000) &+ UInt64(who.rawValue) &* 7919)
    }
    func remember(_ slug: String, _ puppet: Puppet, at time: CFTimeInterval) { lastSeen[slug] = (puppet, time) }
    func note(_ slug: String, does act: Act) { busyUntil[slug] = CACurrentMediaTime() }

    @objc func wake() {
        idleTicks = 0
        guard !isFilming else { return }
        if link == nil, let screen = NSScreen.main ?? NSScreen.screens.first {
            link = screen.displayLink(target: self, selector: #selector(tick))
            link?.add(to: .main, forMode: .common)
        }
        link?.isPaused = false
    }

    @objc private func screensChanged() {
        link?.invalidate()
        link = nil
        wake()
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime(), seen = figures.allObjects.filter(\.isOnShow)
        guard !seen.isEmpty else {
            idleTicks += 1
            if idleTicks > 20 { link.isPaused = true; lastSeen = [:] }
            return
        }
        idleTicks = 0
        let at = NSEvent.mouseLocation
        if hypot(at.x - pointer.at.x, at.y - pointer.at.y) > 0.5 { pointer = (at, now) }
        let rate = seen.map(\.rate).max() ?? 30
        if link.preferredFrameRateRange.preferred != rate { link.preferredFrameRateRange = CAFrameRateRange(minimum: rate / 2, maximum: rate, preferred: rate) }
        // Nobody stares at a pointer that has been lying still.
        let shots = seen.compactMap { $0.advance(to: now, pointer: now - pointer.moved < 4 ? at : nil) }
        guard !shots.isEmpty, let renderer = PuppetRenderer.shared, turn.wait(timeout: .now()) == .success else { return }
        desk.async { [turn] in
            defer { turn.signal() }
            autoreleasepool {
                guard let work = renderer.queue.makeCommandBuffer() else { return }
                for shot in shots {
                    guard let sheet = shot.layer.nextDrawable() else { continue }
                    renderer.draw(shot.pose(for: sheet.texture), into: sheet.texture, with: work)
                    work.present(sheet)
                }
                work.commit()
            }
        }
    }

    /// While filming: move everybody on to `time` and print them.
    func develop(to time: CFTimeInterval) { figures.allObjects.forEach { $0.develop(to: time) } }
}

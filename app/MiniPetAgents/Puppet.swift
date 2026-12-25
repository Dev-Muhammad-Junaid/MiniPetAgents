import Foundation
import simd

/// The five pets this app draws itself. The numbers are the ones Pets.msl knows them by.
enum LivePet: Int, CaseIterable {
    case pip, moss, ember, iris, bolt
    var name: String { ["pip", "moss", "ember", "iris", "bolt"][rawValue] }
    init?(name: String) {
        guard let found = Self.allCases.first(where: { $0.name == name }) else { return nil }
        self = found
    }

    /// How high it reaches at rest, leaves and ears included. The ground is at -0.90.
    var top: Float { [0.99, 1.00, 1.13, 0.89, 1.02][rawValue] }
    /// How far the body gives: Pip is jelly, Bolt is a box.
    fileprivate var give: Float { [1.25, 1, 1.1, 0.9, 0.4][rawValue] }
}

/// What a pet can be up to. A direction is 1 for right and -1 for left.
enum Act: Equatable {
    case rest, work, ask, done, fail, wave, hop, sleep, held, flung
    case walk(Float), dash(Float)

    /// Seconds until the movement starts over.
    var period: Float {
        switch self {
        case .rest, .fail: return 3.6
        case .work, .done: return 1.2
        case .ask, .wave: return 2.4
        case .hop: return 0.92
        case .walk: return 0.56
        case .dash: return 0.40
        case .sleep: return 4.8
        case .held, .flung: return 1.6
        }
    }
    /// Seconds for whatever goes on inside the pet, like bubbles, to come round.
    fileprivate var inside: Float {
        switch self {
        case .work, .ask, .done: return 4.8
        case .walk, .dash, .held, .flung: return 2.4
        case .sleep: return 9.6
        default: return 7.2
        }
    }
    /// Whether it moves enough to be worth sixty pictures a second.
    var isLively: Bool { self != .rest && self != .sleep && self != .fail }
}

// MARK: - One moment

/// Everything that can be set about a picture of a pet: the same list, in the
/// same order, as `Pose` in Pets.msl. A self-test compares the two.
struct Pose {
    var w: Float = 0, h: Float = 0, unit: Float = 60, atX: Float = 0, atY: Float = 0
    var pet: Float = 0, beat: Float = 0
    var moveX: Float = 0, moveY: Float = 0, wide: Float = 1, tall: Float = 1
    var lean: Float = 0, bend: Float = 0, roll: Float = 0
    var turn: Float = 0, nod: Float = 0
    var openL: Float = 1, openR: Float = 1, big: Float = 1, smile: Float = 0
    var lid: Float = 0, slant: Float = 0
    var swing: Float = 0, droop: Float = 0, topL: Float = 0, topR: Float = 0
    var pawL: Float = 0, pawR: Float = 0, waveL: Float = 0, waveR: Float = 0
    var busy: Float = 0, gloom: Float = 0, sheen: Float = 0, melt: Float = 0
    var badge: Float = 0, badgeS: Float = 0, cheer: Float = 0, sleep: Float = 0, shadow: Float = 0    // an act may only take the shadow away, with -1

    static let count = MemoryLayout<Pose>.size / MemoryLayout<Float>.size
    static let names = Mirror(reflecting: Pose()).children.compactMap(\.label)

    subscript(i: Int) -> Float {
        get { withUnsafeBytes(of: self) { $0.load(fromByteOffset: i * 4, as: Float.self) } }
        set { withUnsafeMutableBytes(of: &self) { $0.storeBytes(of: newValue, toByteOffset: i * 4, as: Float.self) } }
    }

    static let still: Pose = { var p = Pose(); for i in 0..<count { p[i] = 0 }; return p }()

    /// Where the top of the pet is, which is what leaves and ears are fixed to.
    fileprivate var crown: SIMD2<Float> { [moveX + 1.7 * (lean + roll) + 2.9 * bend, moveY + 1.8 * (tall - 1)] }
}

// MARK: - The puppet

/// One pet, alive. Give it something to do, move it forward in time and draw `pose`.
///
/// Three things add up to what you see. A script says how an act goes, such as a
/// hop. When the act changes, the difference between where the pet was and where
/// the new script wants it swings out like a spring, so nothing ever cuts. And
/// what is loose, such as leaves, ears and an aerial, is thrown about by how the
/// body really moves.
struct Puppet {
    let who: LivePet
    private(set) var act = Act.rest
    private(set) var pose = Pose()
    /// Where the pointer is, seen from the pet: -1 to 1 each way. Nil when there is nothing to look at.
    var pointer: SIMD2<Float>?
    /// How fast the pet is being carried across the screen, in body units a second.
    var carried = SIMD2<Float>.zero
    /// Blinks, glances and fidgets. Off in pictures that have to repeat exactly.
    var isFree = true
    /// Whether somebody is near, or watching. A pet with nothing to do nods off when nobody is.
    var isWanted = false

    private var since: Float = 0, clock: Float = 0
    private var apart = Pose.still, pace = Pose.still                 // the difference left over from the last act, and its speed
    private var gaze = SIMD2<Float>.zero, gazePace = SIMD2<Float>.zero
    private var loose = SIMD2<Float>.zero, loosePace = SIMD2<Float>.zero     // swinging sideways, flapping up and down
    private var jiggle: Float = 0, jigglePace: Float = 0
    private var crown = SIMD2<Float>.zero, crownPace = SIMD2<Float>.zero
    private var sign: Float = 0                                       // which badge is on show
    private var chance: UInt64
    private var nextBlink: Float = 1.4, blinkAt: Float = -9
    private var nextGlance: Float = 0.8, glance = SIMD2<Float>.zero
    private var nextFidget: Float = 3.2, fidgetAt: Float = -99, fidget = 0

    init(_ who: LivePet, doing act: Act = .rest, seed: UInt64 = 7) {
        self.who = who
        self.act = act
        chance = seed &* 0x9E37_79B9_7F4A_7C15 | 1
        nextBlink = 0.6 + random() * 2.4
        nextFidget = 2.4 + random() * 3
        let p = script(act, 0)
        pose = p; crown = p.crown; sign = p.badge; gaze = [p.turn, p.nod]
    }

    mutating func perform(_ new: Act) {
        guard new != act else { return }
        // Turning round is one step of the same walk.
        let keeps = { (a: Act) -> Bool in if case .walk = a { return true }; if case .dash = a { return true }; return false }
        let start: Float = keeps(new) && keeps(act) ? since : 0
        let old = script(act, since), next = script(new, start)
        for i in 0..<Pose.count { apart[i] += old[i] - next[i] }
        act = new; since = start
        fidgetAt = -99; nextFidget = clock + 2.5 + random() * 4
    }

    /// A knock from outside: a wall, a click. Upwards is positive.
    mutating func knock(_ x: Float, _ y: Float) {
        jigglePace += y * 5
        loosePace.x += x * 14
        pace.lean += x * 2
    }

    /// Whether something is still swinging, or a fidget is going on.
    var isMoving: Bool {
        clock - fidgetAt < 2.2 || clock - blinkAt < 0.3 || abs(jigglePace) > 0.05 || simd_length(loosePace) > 0.6 || simd_length(gazePace) > 0.2 || since < 1.2
    }

    /// As it looks once everything has come to rest, for a single picture.
    mutating func settleDown() {
        let was = isFree
        isFree = false; carried = .zero
        while since < 3 { step(1 / 60) }
        for _ in 0..<120 { step(1 / 60) }
        isFree = was
        pose.openL = act == .sleep ? 0 : 1; pose.openR = pose.openL
    }

    mutating func step(_ dt: Float) {
        let dt = min(max(dt, 0), 0.1)
        guard dt > 0 else { return }
        clock += dt; since += dt
        if isFree, act == .rest, since > 70, !isWanted { perform(.sleep) }
        if act == .sleep, isWanted, since > 0.6 { perform(.rest); fidget = 0; fidgetAt = clock + 0.15; nextFidget = clock + 4 }
        var p = script(act, since)
        p.beat = (pose.beat + dt / (isFree ? act.inside : act.period)).truncatingRemainder(dividingBy: 1)
        if isFree { live(&p) } else if act == .rest { let u = since.truncatingRemainder(dividingBy: act.period) / act.period; if u > 0.74, u < 0.90 { p.openL = 0; p.openR = 0 } }

        // What is left of the last act.
        let steps = max(1, Int((dt * 240).rounded(.up))), h = dt / Float(steps)
        for i in 0..<Pose.count {
            let (quick, calm) = Self.spring[i]
            guard quick > 0 else { apart[i] = 0; continue }
            var x = apart[i], v = pace[i]
            for _ in 0..<steps { v += (-quick * quick * x - 2 * calm * quick * v) * h; x += v * h }
            apart[i] = x; pace[i] = v
            p[i] += x
        }

        // The eyes jump to what they look at, and the head follows a little.
        let look = SIMD2(p.turn, p.nod)
        for _ in 0..<steps { gazePace += ((look - gaze) * 480 - gazePace * 38) * h; gaze += gazePace * h }
        p.turn = gaze.x; p.nod = gaze.y
        p.lean += 0.035 * gaze.x; p.roll += 0.02 * gaze.x

        // Whatever is loose is thrown about by the body, and by being carried.
        let top = p.crown, speed = (top - crown) / dt + carried / (1 + simd_length(carried) / 5)
        let push = simd_clamp(speed - crownPace, SIMD2(repeating: -6), SIMD2(repeating: 6)) / Float(steps)
        crown = top; crownPace = speed
        for _ in 0..<steps {
            loosePace += (-loose * 150 - loosePace * 5.6) * h - push * SIMD2(8, 2.6); loose += loosePace * h
            jigglePace += (-jiggle * 420 - jigglePace * 9) * h - push.y * 0.42; jiggle += jigglePace * h
        }
        loose = simd_clamp(loose, SIMD2(repeating: -1.6), SIMD2(repeating: 1.6)); jiggle = min(max(jiggle, -0.16), 0.16)
        p.swing += loose.x; p.topL -= 0.45 * loose.y; p.topR -= 0.45 * loose.y
        p.bend += 0.018 * loose.x * who.give
        if act == .held { p.roll += 0.13 * loose.x }
        let give = 0.10 * tanh(jiggle / 0.10) * who.give
        p.tall *= 1 + give; p.wide *= 1 - 0.6 * give
        if who == .bolt { p.tall = 1 + (p.tall - 1) * 0.55; p.wide = 1 + (p.wide - 1) * 0.55; p.bend = 0; p.lean *= 0.6 }

        // One badge leaves before the next one arrives.
        if p.badge != sign, p.badge > 0 { if p.badgeS < 0.05 || pose.badgeS < 0.05 { sign = p.badge } }
        p.badge = sign; p.badgeS = max(p.badgeS, 0)
        for path in Self.shares { p[keyPath: path] = min(max(p[keyPath: path], 0), 1) }
        p.pawL = max(p.pawL, 0); p.pawR = max(p.pawR, 0); p.openL = max(p.openL, 0); p.openR = max(p.openR, 0)

        for i in 0..<Pose.count where Self.spring[i].quick > 0 && apart[i] != 0 { if abs(apart[i]) < 1e-5, abs(pace[i]) < 1e-4 { apart[i] = 0; pace[i] = 0 } }
        pose = p
    }

    /// Settings that are a share of something, and mean nothing beyond it.
    private static let shares: [WritableKeyPath<Pose, Float>] = [\.smile, \.busy, \.gloom, \.melt, \.sleep, \.lid]

    /// How each setting catches up after a change of act: how quickly, and how calmly.
    /// Eyes are quick, a body has weight, and a badge pops. Zero means at once.
    private static let spring: [(quick: Float, calm: Float)] = Pose.names.map { name in
        switch name {
        case "moveX", "moveY", "wide", "tall", "lean", "bend", "roll": return (15, 0.52)
        case "openL", "openR", "big", "smile", "lid", "slant": return (24, 0.80)
        case "droop", "topL", "topR", "swing": return (12, 0.36)
        case "pawL", "pawR", "waveL", "waveR": return (17, 0.60)
        case "badgeS": return (19, 0.42)
        case "busy", "gloom", "melt", "sleep", "sheen", "shadow": return (9, 0.95)
        default: return (0, 1)
        }
    }

    private mutating func random() -> Float {
        chance ^= chance << 13; chance ^= chance >> 7; chance ^= chance << 17
        return Float(chance >> 40) / Float(1 << 24)
    }
}

// MARK: - Scripts

private let tau = 2 * Float.pi
/// Back and forth once every `period` seconds, from -1 to 1.
private func sway(_ t: Float, _ period: Float, _ at: Float = 0) -> Float { sin(tau * (t / period + at)) }
/// From 0 to 1 between two moments, starting and stopping softly.
private func glide(_ t: Float, _ from: Float, _ to: Float) -> Float { let x = min(max((t - from) / (to - from), 0), 1); return x * x * (3 - 2 * x) }
/// Up and down again between two moments.
private func bump(_ t: Float, _ from: Float, _ to: Float) -> Float { t <= from || t >= to ? 0 : 0.5 - 0.5 * cos(tau * (t - from) / (to - from)) }
/// Values at a few moments, with a soft turn at each.
private func keys(_ t: Float, _ points: KeyValuePairs<Float, Float>) -> Float {
    var before = points[0]
    for point in points { if t <= point.key { return before.value + (point.value - before.value) * glide(t, before.key, max(point.key, before.key + 1e-4)) }; before = point }
    return before.value
}
/// One jump, from 0 to 1: crouch, stretch, hang, land, settle.
private func jump(_ p: inout Pose, _ u: Float, _ height: Float) {
    let air = min(max((u - 0.24) / 0.46, 0), 1)
    p.moveY += height * 4 * air * (1 - air)
    let effort = min(1, 0.35 + height * 1.8), tall = 1 + (keys(u, [0: 1, 0.17: 0.85, 0.31: 1.09, 0.47: 0.99, 0.63: 1.05, 0.76: 0.86, 0.89: 1.02, 1: 1]) - 1) * effort
    p.tall *= tall; p.wide *= 1 / tall.squareRoot()
}

private extension Puppet {
    /// Where everything is, `t` seconds into an act.
    func script(_ act: Act, _ t: Float) -> Pose {
        var p = Pose()
        p.pet = Float(who.rawValue)
        let floats = who == .pip
        func breathe(_ size: Float, _ period: Float) { p.tall += size * sway(t, period); p.wide -= size * 0.6 * sway(t, period, -0.05) }
        func hover(_ height: Float, _ size: Float, _ period: Float) { if floats { p.moveY += height + size * sway(t, period, -0.2) } }
        func flicker(_ height: Float, _ size: Float) {               // Ember's tongues are never still
            guard who == .ember else { return }
            p.topR += height + size * (0.6 * sway(t, 0.4) + 0.4 * sway(t, 0.3, 0.3)); p.topL += height * 0.8 + size * (0.6 * sway(t, 0.3, 0.6) + 0.5 * sway(t, 0.6, 0.1))
        }

        switch act {
        case .rest:
            breathe(0.026, 3.6); hover(0.06, 0.045, 3.6)
            p.lean = 0.018 * sway(t, 3.6, 0.15); p.moveX = floats ? 0.028 * sway(t, 3.6, 0.05) : 0
            p.sheen = 0.05 * sway(t, 3.6)
            flicker(0.02, 0.10)

        case .work:
            p.busy = 1; p.lid = 0.10
            // Reading: four stops along a line, then back to the start of the next.
            let along = (t / 1.2).truncatingRemainder(dividingBy: 1) * 5
            p.turn = along < 4 ? -0.42 + 0.28 * along.rounded(.down) : -0.42; p.nod = -0.32
            hover(0.05, 0.03, 1.2); breathe(0.012, 1.2)
            switch who {
            case .pip: p.tall += 0.025 + 0.018 * sway(t, 0.6)
            case .moss:                                              // drumming with his leaves
                let left = max(0, sway(t, 0.6)), right = max(0, -sway(t, 0.6)), hit = abs(sway(t, 0.6))
                p.topL = 0.50 * left - 0.10; p.topR = 0.50 * right - 0.10; p.tall += 0.012 - 0.026 * hit; p.wide += 0.014 * hit; p.roll = 0.022 * sway(t, 0.6)
            case .ember: flicker(0.44, 0.24); p.tall += 0.02
            case .iris: p.topL = 0.45 * bump(t.truncatingRemainder(dividingBy: 1.2), 0.10, 0.34); p.topR = 0.45 * bump(t.truncatingRemainder(dividingBy: 1.2), 0.66, 0.90); p.roll = 0.014 * sway(t, 1.2)
            case .bolt: p.moveY = 0.012 * abs(sway(t, 0.6)); p.swing = 0.25 * sway(t, 0.6)
            }

        case .ask:
            p.big = 1.16; p.nod = 0.10; p.badge = 1; p.badgeS = 1
            let u = t.truncatingRemainder(dividingBy: 2.4)
            hover(0.05, 0.02, 2.4); breathe(0.012, 1.2)
            jump(&p, u / 0.52, 0.17); jump(&p, (u - 0.52) / 0.52, 0.12)
            p.badgeS += 0.12 * bump(u, 0.12, 0.62) + 0.08 * bump(u, 0.62, 1.12)
            p.roll = -0.055 * glide(u, 1.10, 1.35) * (1 - glide(u, 2.10, 2.35))
            p.pawL = 1; p.waveL = 0.95 + 0.26 * sway(t, 0.4)          // like a hand up in class
            if who == .moss { p.pawL = 0; p.topL = 0.42 + 0.16 * sway(t, 0.4); p.topR = 0.42 - 0.16 * sway(t, 0.4) }
            if who == .iris { p.topL = 0.18; p.topR = 0.18 }
            flicker(0.18, 0.14)

        case .done:
            p.smile = 1; p.badge = 2; p.badgeS = 1
            hover(0.05, 0.02, 1.2)
            // Two hops with both paws up, then a contented sway.
            jump(&p, t / 0.60, 0.36); jump(&p, (t - 0.60) / 0.56, 0.20)
            let calm = glide(t, 1.0, 1.5), up = 1 - glide(t, 1.05, 1.35)
            p.roll = 0.050 * sway(t, 1.2) * calm; p.moveY += 0.030 * abs(sway(t, 1.2)) * calm; p.tall += 0.014 * abs(sway(t, 1.2, 0.05)) * calm
            p.pawL = up; p.pawR = up; p.waveL = 0.85 + 0.25 * sway(t, 0.3); p.waveR = 0.85 - 0.25 * sway(t, 0.3)
            p.cheer = min(max((t - 0.10) / 0.95, 0), 1)
            if who == .moss { p.pawL = 0; p.pawR = 0; p.topL = 0.42 * up + 0.14 + 0.12 * sway(t, 0.6); p.topR = 0.42 * up + 0.14 - 0.12 * sway(t, 0.6) }
            if who == .iris { p.topL = 0.10; p.topR = 0.10; p.sheen = 0.12 * sway(t, 1.2) }
            flicker(0.22, 0.16)

        case .fail:
            let sinks = glide(t, 0.10, 0.45), jolt = bump(t, 0, 0.30)
            p.gloom = sinks; p.droop = sinks * (who == .iris || who == .moss ? 0.75 : 1); p.melt = sinks; p.big = 1 + 0.18 * jolt
            p.tall = 1 + 0.08 * jolt - 0.12 * sinks; p.wide = 1 - 0.04 * jolt + 0.05 * sinks
            breathe(0.012 * sinks, 3.6)
            p.lid = 0.28 * sinks; p.slant = 0.45 * sinks; p.nod = -0.32 * sinks
            p.turn = 0.50 * sin(tau * 1.9 * (t - 0.4)) * bump(t, 0.4, 2.0) + 0.10 * sway(t, 3.6) * glide(t, 2.0, 2.6)     // "no, no, no"

        case .wave:
            hover(0.05, 0.02, 2.4); breathe(0.012, 1.2)
            p.big = 1.06; p.pawR = 1; p.waveR = 0.92 + 0.40 * sway(t, 0.4); p.roll = -0.045 + 0.018 * sway(t, 0.4); p.nod = 0.06
            p.smile = bump(t.truncatingRemainder(dividingBy: 2.4), 1.1, 2.4) > 0.12 ? 1 : 0
            if who == .moss { p.pawR = 0; p.topR = 0.20 + 0.50 * sway(t, 0.4); p.topL = -0.05; p.roll = -0.06 + 0.02 * sway(t, 0.4) }
            if who == .iris { p.topR = 0.12 * sway(t, 0.4) }
            flicker(0.10, 0.14)

        case .hop:
            let u = t.truncatingRemainder(dividingBy: 0.92) / 0.92, air = bump(u, 0.16, 0.80)
            hover(0.05, 0, 1); jump(&p, u, 0.42)
            p.smile = 1; p.pawL = air; p.pawR = air; p.waveL = 0.55 + 0.45 * air; p.waveR = p.waveL
            if who == .moss { p.pawL = 0; p.pawR = 0 }
            flicker(0.15, 0.12)

        case .walk(let way), .dash(let way):
            var fast: Float = 0, step: Float = 0.56
            if case .dash = act { fast = 1; step = 0.40 }
            p.turn = 0.62 * way; p.nod = -0.05; p.lid = 0.14 * fast; p.slant = -0.30 * fast
            // Pip glides, Moss rolls along, Ember skitters, Iris trots and Bolt stomps.
            let height: Float = [0.02, 0.10, 0.09, 0.15, 0.06][who.rawValue], tilt: Float = [0.02, 0.09, 0.05, 0.03, 0.06][who.rawValue]
            let foot = t / step, up = abs(sin(.pi * foot))
            hover(0.07, 0.03, step * 2)
            p.moveY += height * (1 + 0.4 * fast) * up; p.roll = tilt * sin(tau * foot / 2) + 0.03 * way
            p.tall = 1 + (floats ? 0.02 * sway(t, step) : 0.07 * (up - 0.55)); p.wide = 1 / p.tall.squareRoot()
            p.lean = (floats ? 0.15 : 0.08) * way * (1 + 0.6 * fast)
            p.swing = -(floats ? 0.9 : 0.55) * way * (1 + 0.5 * fast)
            if who == .iris { p.topL = -0.25 * fast; p.topR = -0.25 * fast }
            flicker(0.05 + 0.15 * fast, 0.10)

        case .sleep:
            p.openL = 0; p.openR = 0; p.sleep = 1; p.nod = -0.22
            p.tall = 0.955; p.wide = 1.03; breathe(0.026, 4.8); hover(0.01, 0.015, 4.8)
            p.droop = 0.24; p.roll = 0.03
            flicker(-0.10, 0.05)

        case .held:
            p.shadow = -1; p.moveY = 0.20; p.tall = 1.09; p.wide = 0.95; p.big = 1.12; p.nod = 0.30     // off the ground
            p.pawL = who == .moss ? 0 : 0.85; p.pawR = p.pawL; p.waveL = -0.75 + 0.16 * sway(t, 0.8); p.waveR = -0.75 - 0.16 * sway(t, 0.8)
            if who == .moss { p.topL = 0.2; p.topR = 0.2 }
            flicker(0.10, 0.14)

        case .flung:
            p.shadow = -1; p.moveY = 0.20; p.big = 1.20; p.pawL = who == .moss ? 0 : 1; p.pawR = p.pawL; p.waveL = 0.35 + 0.35 * sway(t, 0.4); p.waveR = 0.35 - 0.35 * sway(t, 0.4)
            p.tall = 1.04; p.wide = 0.98; p.roll = 0.05 * sway(t, 0.8)
            if who == .moss { p.topL = 0.35 * sway(t, 0.4); p.topR = -0.35 * sway(t, 0.4) }
            flicker(0.25, 0.20)
        }
        return p
    }

    /// What nobody told the pet to do.
    mutating func live(_ p: inout Pose) {
        let isAwake = act != .sleep, isCalm = act == .rest || act == .done
        // Looking at the pointer, or at nothing in particular.
        var attention: Float = 0
        switch act {
        case .rest, .wave, .ask, .held, .done: attention = 1
        case .fail: attention = 0.3
        default: break
        }
        if let pointer, attention > 0 {
            p.turn += (pointer.x * 0.62 - p.turn) * attention; p.nod += (pointer.y * 0.62 - p.nod) * attention
        } else if act == .rest {
            if clock > nextGlance {
                let goesHome = random() < 0.45
                let to: SIMD2<Float> = goesHome ? [0, 0.02] : [(random() - 0.5) * 1.1, random() * 0.5 - 0.18]
                if simd_distance(to, glance) > 0.45, random() < 0.6 { blinkAt = clock }     // a big look comes with a blink
                glance = to; nextGlance = clock + 0.9 + random() * (goesHome ? 3.2 : 1.6)
            }
            p.turn += glance.x; p.nod += glance.y
        }
        // Blinking, now and then twice.
        if clock > nextBlink {
            blinkAt = clock
            nextBlink = clock + (random() < 0.16 ? 0.24 : 2.2 + random() * 3.6)
        }
        let shut = keys(clock - blinkAt, [0: 0, 0.055: 1, 0.085: 1, 0.18: 0])
        if isAwake, p.smile < 0.5 { p.openL *= 1 - shut; p.openR *= 1 - shut; p.tall *= 1 - 0.012 * shut }

        guard isCalm else { return }
        if clock > nextFidget, act == .rest { fidget = Int(random() * 5); fidgetAt = clock; nextFidget = clock + 5 + random() * 6 }
        let t = clock - fidgetAt
        guard act == .rest, t < 2.2 else { return }
        switch fidget {
        case 0:                                                      // a stretch
            p.tall *= 1 + 0.07 * bump(t, 0.05, 1.0) - 0.05 * bump(t, 0.85, 1.35); p.wide *= 1 - 0.04 * bump(t, 0.05, 1.0) + 0.03 * bump(t, 0.85, 1.35)
            let shut = glide(t, 0.10, 0.25) * (1 - glide(t, 0.80, 0.92)); p.openL *= 1 - shut; p.openR *= 1 - shut
        case 1: jump(&p, t / 0.56, 0.16)                               // a hop
        case 2:                                                      // a tilt of the head
            let hold = glide(t, 0, 0.22) * (1 - glide(t, 1.25, 1.5)); p.roll += 0.10 * hold; p.turn += 0.25 * hold; p.nod += 0.12 * hold; p.big += 0.06 * hold
        case 3:                                                      // a little dance
            p.roll += 0.07 * sway(t, 0.5) * bump(t, 0, 1.5); p.moveY += 0.04 * abs(sway(t, 0.5)) * bump(t, 0, 1.5)
            p.smile = t > 0.15 && t < 1.35 ? 1 : 0
        default:                                                     // something only this one does
            switch who {
            case .pip: p.busy = 0.85 * bump(t, 0, 1.9); p.tall *= 1 + 0.03 * bump(t, 0, 0.8)
            case .moss: let shake = bump(t, 0, 0.9); p.topL += 0.30 * sway(t, 0.13) * shake; p.topR -= 0.30 * sway(t, 0.13) * shake; p.lean += 0.02 * sway(t, 0.13) * shake
            case .ember: let flare = bump(t, 0, 1.2); p.topR += 0.60 * flare; p.topL += 0.45 * flare; p.busy = flare; p.tall *= 1 + 0.03 * flare
            case .iris: p.topR += 0.55 * bump(t, 0, 0.16) + 0.55 * bump(t, 0.20, 0.36); p.openR *= 1 - glide(t, 0.60, 0.70) * (1 - glide(t, 0.98, 1.10)); p.roll += 0.05 * bump(t, 0.5, 1.3)
            case .bolt: p.busy = bump(t, 0, 2.0); p.swing += 0.8 * sway(t, 0.35) * bump(t, 0, 0.9)
            }
        }
    }
}

// MARK: - Pictures that repeat

extension Puppet {
    /// One turn of an act in `count` even steps, ending where it began, for apps
    /// that play pictures from a sheet.
    static func loop(_ who: LivePet, _ act: Act, count: Int) -> [Pose] {
        var puppet = Puppet(who, doing: act)
        puppet.isFree = false
        let fine = 12, dt = act.period / Float(count * fine)
        // Long enough for the start of the act to be over and for leaves to fall into step.
        for _ in 0..<(max(2, Int((4 / act.period).rounded(.up))) * count * fine) { puppet.step(dt) }
        return (0..<count).map { _ in
            let pose = puppet.pose
            for _ in 0..<fine { puppet.step(dt) }
            return pose
        }
    }
}

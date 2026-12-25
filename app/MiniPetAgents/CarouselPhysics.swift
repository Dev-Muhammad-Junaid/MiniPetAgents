import Foundation

/// The row of pets as one continuous position.
///
/// 2.0 means pet 2 is at the front and 2.5 is halfway to pet 3. Everything on
/// screen is derived from that number, so a swipe moves the pets with your
/// fingers like a picker wheel instead of fading between fixed places. Pure
/// value type, so the feel can be tested: it must arrive without bouncing and
/// always stop exactly on a pet.
struct CarouselPhysics: Equatable {
    private(set) var position: Double = 0
    private(set) var velocity: Double = 0
    private(set) var target: Double?
    private(set) var count = 0

    /// Finger travel that moves the row by one pet.
    static let pointsPerPet: Double = 92
    /// With fewer pets than this a ring would show the same pet twice.
    static let ringMinimum = 5
    /// How quickly the row settles, in radians per second. The spring is
    /// critically damped, which is the fastest a spring can arrive without
    /// overshooting.
    static let stiffness: Double = 15

    var isRing: Bool { count >= Self.ringMinimum }
    var isMoving: Bool { target != nil }
    var selection: Int { index(for: Int(position.rounded())) }

    /// The pet at a slot number, wrapping round the ring.
    func index(for slot: Int) -> Int {
        guard count > 0 else { return 0 }
        return isRing ? ((slot % count) + count) % count : min(max(slot, 0), count - 1)
    }

    mutating func setCount(_ n: Int, keeping selected: Int? = nil) {
        guard n != count || selected != nil else { return }
        count = n
        position = Double(min(max(selected ?? selection, 0), max(0, n - 1)))
        velocity = 0
        target = nil
    }

    /// Direct movement under the fingers, in points. `dt` keeps a running
    /// velocity for the release.
    mutating func drag(points: Double, dt: Double) {
        guard count > 1 else { return }
        target = nil
        var delta = -points / Self.pointsPerPet
        if !isRing {
            // Resistance past either end, so the edge feels like an edge.
            let limit = Double(count - 1)
            if (position <= 0 && delta < 0) || (position >= limit && delta > 0) { delta *= 0.3 }
            position = min(max(position + delta, -0.45), limit + 0.45)
        } else {
            position += delta
        }
        if dt > 0 {
            // Smoothed: one late event should not decide where a swipe lands.
            velocity = velocity * 0.6 + (delta / min(max(dt, 1.0 / 240), 0.1)) * 0.4
        }
    }

    /// Fingers lifted. Work out where the swipe would coast to, and make the
    /// nearest pet to that point the destination.
    mutating func release(pausedFor pause: Double = 0) {
        guard count > 0 else { return }
        // Fingers that stopped before lifting meant to stop.
        if pause > 0.08 { velocity = 0 }
        let coast = velocity * 0.09
        settle(on: (position + min(max(coast, -2.4), 2.4)).rounded())
    }

    /// Go to a particular pet, the short way round.
    mutating func select(_ i: Int) {
        guard count > 0 else { return }
        var t = Double(i)
        if isRing {
            let n = Double(count)
            t += ((position - t) / n).rounded() * n
        }
        settle(on: t)
    }

    mutating func step(by slots: Int) {
        settle(on: (target ?? position.rounded()) + Double(slots))
    }

    private mutating func settle(on t: Double) {
        target = isRing ? t : min(max(t, 0), Double(max(0, count - 1)))
    }

    /// Arrive at once, for Reduce Motion and when nobody is looking.
    mutating func finish() {
        guard let t = target else { return }
        position = t
        velocity = 0
        target = nil
    }

    /// Advance the spring by `dt` seconds, using the exact solution rather
    /// than small steps, so it behaves the same at 60 and 120 Hz.
    mutating func advance(_ dt: Double) {
        guard let t = target else { return }
        let w = Self.stiffness
        let x = position - t
        // A fast swipe towards a near pet would carry it past. Limiting the
        // velocity to what a critically damped spring can absorb prevents it.
        let v = x == 0 ? 0 : (x > 0 ? max(velocity, -w * x) : min(velocity, -w * x))
        let c = v + w * x
        let e = exp(-w * dt)
        position = t + (x + c * dt) * e
        velocity = (v - w * c * dt) * e
        if abs(position - t) < 0.001, abs(velocity) < 0.01 {
            // Left unwrapped on purpose: renumbering the slots here would
            // restart every sprite the moment the row came to rest.
            position = t
            velocity = 0
            target = nil
        }
    }
}

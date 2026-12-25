// The close-up film: a room for every pet, then everybody together. The pets do
// only what they do in the app. Needs `brew install ffmpeg`.
//
//     scripts/make-pets.sh movie pets.mp4              the film
//     scripts/make-pets.sh movie look.png 1 2.5 4      a few moments of it, to look at
import AppKit
import simd

private let W: CGFloat = 1920, H: CGFloat = 1080, fps: Float = 60, length: Float = 28.4
/// When the camera leaves for each room.
private let moves: [Float] = [0, 5.4, 9.3, 13.2, 17.7, 21.8]
private let grounds: [(top: Int, bottom: Int)] = [(0xFFD9A8, 0xFF9E7D), (0xFFE9A3, 0xF7C55A), (0x3B2470, 0x1C1042), (0x14808A, 0x0A4A5C), (0x8B7BFF, 0x5B3FE0), (0x17171B, 0x0A0A0C)]

/// Somebody on the stage. Places are in pixels from the middle of the room, up is positive.
private struct Player {
    var pet: Puppet, room: Int, size: CGFloat, home: CGFloat
    /// What to do when, in seconds from when the camera sets off, and what the app would call it.
    var cues: [(at: Float, act: Act, says: String)]
    var says = "", x: CGFloat = 0, y: CGFloat = 0, fall: CGFloat = 0, isHeld = false
}

private func glide(_ t: Float, _ from: Float, _ to: Float) -> CGFloat { let x = CGFloat(min(max((t - from) / (to - from), 0), 1)); return x * x * (3 - 2 * x) }
private func along(_ path: [(Float, CGFloat, CGFloat)], at t: Float) -> CGPoint {
    let i = max(1, path.firstIndex { $0.0 > t } ?? path.count - 1), (a, b) = (path[i - 1], path[i]), u = glide(t, a.0, b.0)
    return CGPoint(x: a.1 + (b.1 - a.1) * u, y: a.2 + (b.2 - a.2) * u)
}
private func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor { CGColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha) }

/// The pointer: it carries Pip about in the first room, and strolls over everybody's heads in the last. From the middle of the room's floor.
private let carry: [(Float, CGFloat, CGFloat)] = [(0, 1100, 60), (0.7, 1100, 60), (1.6, 40, 545), (1.85, 30, 530), (2.2, 10, 625), (2.6, -340, 640), (3.0, 340, 640), (3.4, -40, 630), (3.62, 20, 620), (4.4, 520, 250), (5.4, 1200, 200)]
private let stroll: [(Float, CGFloat, CGFloat)] = [(0, -1200, 700), (1.0, -1200, 620), (2.0, -640, 560), (3.5, 640, 560), (4.3, 1250, 420)]
private let grab: (from: Float, to: Float) = (1.85, 3.62)

extension Studio {
    static func movie() throws {
        let draw = try painter(), fit = PetFit(units: 3.7, ground: 0.12, spill: 0)
        func alone(_ who: LivePet, _ cues: [(Float, Act, String)]) -> Player {
            Player(pet: Puppet(who, doing: cues[0].1, seed: UInt64(who.rawValue + 3)), room: who.rawValue, size: 296 * fit.units, home: 0, cues: cues.map { (at: $0.0, act: $0.1, says: $0.2) })
        }
        var cast = [
            alone(.pip, [(0, .sleep, "Asleep"), (1.25, .rest, "Awake"), (1.85, .held, "Picked up"), (3.62, .flung, "Picked up"), (3.95, .wave, "Hello")]),
            alone(.moss, [(0, .work, "Drumming…"), (2.0, .done, "Done")]),
            alone(.ember, [(0, .work, "Cooking…"), (1.9, .ask, "Needs you")]),
            alone(.iris, [(0, .walk(1), "Scampering…"), (1.35, .rest, "Winking"), (2.75, .fail, "Failed")]),
            alone(.bolt, [(0, .work, "Crunching…"), (1.7, .done, "Done"), (3.2, .sleep, "Asleep")]),
        ]
        cast += LivePet.allCases.enumerated().map { i, who in
            Player(pet: Puppet(who, seed: UInt64(i + 20)), room: 5, size: 150 * fit.units, home: CGFloat(i - 2) * 330,
                   cues: [(0, .rest, ""), (3.9 + 0.12 * Float(i), .hop, ""), (4.85 + 0.12 * Float(i), .wave, "")])
        }
        var camera: CGFloat = 0, pan: CGFloat = 0
        let times = args.dropFirst(2).compactMap(Float.init), film = times.isEmpty ? try Film(to: args[1], width: Int(W), height: Int(H), rate: Int(fps)) : nil
        var stills: [CGImage] = []
        for n in 0..<Int(length * fps) {
            let t = Float(n) / fps, room = moves.lastIndex { t >= $0 }!, dt = 1 / CGFloat(fps)
            // The camera goes the way the row of pets does in the app: on a spring, but without a bounce.
            for _ in 0..<4 { pan += ((CGFloat(room) - camera) * 62 - pan * 15.8) * dt / 4; camera += pan * dt / 4 }
            let hand: CGPoint? = t < 5.4 ? along(carry, at: t) : room == 5 ? along(stroll, at: t - moves[5]) : nil

            for i in cast.indices {
                let s = t - moves[cast[i].room], unit = cast[i].size / fit.units
                guard s >= 0 || cast[i].room == 0 else { continue }
                while let cue = cast[i].cues.first, s >= cue.at { cast[i].pet.perform(cue.act); cast[i].says = cue.says; cast[i].cues.removeFirst() }
                let before = CGPoint(x: cast[i].x, y: cast[i].y)
                switch (cast[i].room, hand) {
                case (0, let hand?) where s >= grab.from && s < grab.to:
                    (cast[i].x, cast[i].y) = (hand.x - 30, max(0, hand.y - 530)); cast[i].isHeld = true
                case (0, _) where cast[i].isHeld:                          // let go
                    cast[i].fall -= 5600 * dt; cast[i].y += cast[i].fall * dt
                    if cast[i].y <= 0 { cast[i].pet.knock(0, -0.9); cast[i].y = 0; cast[i].isHeld = false }
                case (3, _): cast[i].x = min(0, -860 + 640 * CGFloat(s))      // trots in, as fast as her legs go
                default: break
                }
                cast[i].pet.isWanted = hand != nil && s > 1.2
                cast[i].pet.carried = [Float((cast[i].x - before.x) / dt / unit) - Float(pan * W / unit) * 0.5, Float((cast[i].y - before.y) / dt / unit)]
                cast[i].pet.pointer = hand.flatMap { hand in
                    let away = SIMD2(Float((hand.x - cast[i].x - cast[i].home) / unit), Float((hand.y - cast[i].y) / unit - 1)) / 2.2
                    return abs(hand.x) > 1050 || s < 1 ? nil : simd_clamp(away, SIMD2(repeating: -1), SIMD2(repeating: 1))
                }
                cast[i].pet.step(1 / fps)
            }
            guard film != nil || times.contains(where: { Int($0 * fps) == n }) else { continue }

            let c = canvas(Int(W), Int(H))
            for r in grounds.indices {
                let left = (CGFloat(r) - camera) * W, floor: CGFloat = r == 5 ? 330 : 250
                guard abs(left) < W else { continue }
                c.saveGState(); c.translateBy(x: left, y: 0); c.clip(to: CGRect(x: 0, y: 0, width: W + 1, height: H))
                let paint = CGGradient(colorsSpace: PuppetRenderer.colors, colors: [color(grounds[r].top), color(grounds[r].bottom)] as CFArray, locations: nil)!
                c.drawRadialGradient(paint, startCenter: CGPoint(x: W / 2, y: H * 0.52), startRadius: 0, endCenter: CGPoint(x: W / 2, y: H * 0.52), endRadius: W * 0.62, options: .drawsAfterEndLocation)
                for player in cast where player.room == r {
                    var pose = player.pet.pose
                    if r == 3 { wink(&pose, t - moves[3] - 1.75) }
                    let box = CGRect(x: W / 2 + player.home + player.x - player.size / 2, y: floor + player.y - fit.ground * player.size, width: player.size, height: player.size)
                    c.draw(draw.picture(fit.pose(pose, height: player.size, in: box.size, scale: 1))!, in: box)
                    let dark = r < 2 ? 0x3A1D12 : 0xFFFFFF
                    write(player.pet.who.name.capitalized, r == 5 ? 38 : 76, .bold, color(dark), W / 2 + player.home, r == 5 ? 236 : 128, c)
                    if r < 5 { write(player.says, 40, .medium, color(dark, 0.72), W / 2, 66, c) }
                }
                if r == 5 {
                    let shown = glide(t, moves[5] + 4.2, moves[5] + 4.8)
                    write("Mini Pet Agents", 104, .bold, color(0xFFFFFF, shown), W / 2, 850 - 24 * (1 - shown), c)
                    write("Your coding agents, alive in the notch", 42, .medium, color(0xFFFFFF, 0.62 * shown), W / 2, 780 - 24 * (1 - shown), c)
                }
                if let hand, r == (t < 5.4 ? 0 : 5) { arrow(at: CGPoint(x: W / 2 + hand.x, y: floor + hand.y), isDown: r == 0 && t >= grab.from && t < grab.to, c) }
                c.restoreGState()
            }
            if let film { film.add(c) } else { stills.append(c.makeImage()!) }
        }
        if let film { return try film.finish() }
        let sheet = canvas(Int(W), (stills.count + 1) / 2 * Int(H / 2))
        for (i, still) in stills.enumerated() { sheet.draw(still, in: CGRect(x: CGFloat(i % 2) * W / 2, y: CGFloat(sheet.height) - CGFloat(i / 2 + 1) * H / 2, width: W / 2, height: H / 2)) }
        save(sheet.makeImage()!, args[1])
    }

    /// What Iris does when nobody is looking. In the app it comes at a moment of its own choosing.
    private static func wink(_ p: inout Pose, _ t: Float) {
        let shut = Float(glide(t, 0, 0.10) * (1 - glide(t, 0.40, 0.52)))
        p.openR *= 1 - shut; p.topR += 0.5 * shut; p.roll += 0.06 * Float(glide(t, -0.05, 0.2) * (1 - glide(t, 0.5, 0.8)))
    }

    private static func arrow(at p: CGPoint, isDown: Bool, _ c: CGContext) {
        let k: CGFloat = isDown ? 3.1 : 3.5, shape = CGMutablePath()
        shape.addLines(between: [(0, 0), (0, 16.5), (3.9, 12.9), (6.6, 19), (9.1, 17.9), (6.4, 11.9), (11.7, 11.9)].map { CGPoint(x: p.x + $0.0 * k, y: p.y - $0.1 * k) })
        shape.closeSubpath()
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -5), blur: 14, color: CGColor(gray: 0, alpha: 0.35))
        c.addPath(shape); c.setFillColor(CGColor(gray: 0.04, alpha: 1)); c.setStrokeColor(CGColor(gray: 1, alpha: 1)); c.setLineWidth(4); c.setLineJoin(.round)
        c.drawPath(using: .fillStroke)
        c.restoreGState()
    }
}

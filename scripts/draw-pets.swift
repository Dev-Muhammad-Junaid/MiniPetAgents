#!/usr/bin/env swift
// Draws the pets that come with the app.
//
//     swift scripts/draw-pets.swift app/MiniPetAgents/StarterPets
//
// Every pet is the app's own mark, a round head with two eyes, given a body, a
// colour and something on its head. They are drawn from numbers rather than
// pictures, so a change to a pose reaches every pet, and anyone can add one by
// adding a line to `cast`. The output is a petdex sheet: 8 columns by 9 rows of
// 192 by 208 pixel frames.
import AppKit

struct Look {
    enum Top { case none, sprout, flame, ears, antenna }
    let slug: String, name: String, about: String
    let light: UInt32, base: UInt32, dark: UInt32
    let top: Top
    var corner: CGFloat = 1          // 1 is a circle, less is squarer
    var width: CGFloat = 1
}

let cast = [
    Look(slug: "pip", name: "Pip", about: "The one on the icon. Calm, curious, first to say hello.",
         light: 0xFFFFFF, base: 0xDCE9F6, dark: 0x8FB0D0, top: .none),
    Look(slug: "moss", name: "Moss", about: "Grows on you. Never in a hurry, always finishes.",
         light: 0xD9F7C4, base: 0x86D46B, dark: 0x3F8F3C, top: .sprout, corner: 0.86, width: 1.06),
    Look(slug: "ember", name: "Ember", about: "Runs warm. Best with a deadline.",
         light: 0xFFE3B0, base: 0xFF9A4A, dark: 0xD2502A, top: .flame),
    Look(slug: "iris", name: "Iris", about: "Sees everything, mentions half of it.",
         light: 0xE9DCFF, base: 0xA98BF5, dark: 0x6A48C8, top: .ears),
    Look(slug: "bolt", name: "Bolt", about: "Built for tests. Beeps when they pass.",
         light: 0xFFF6BF, base: 0xF7CF45, dark: 0xB98512, top: .antenna, corner: 0.62, width: 1.02),
]

// MARK: - Pose

enum Eyes { case open, closed, happy, sad, cross }
enum Prop { case none, laptop, tick, question, tear }

struct Pose {
    var y: CGFloat = 0, sx: CGFloat = 1, sy: CGFloat = 1, lean: CGFloat = 0
    var eyes = Eyes.open, look = CGPoint.zero, smile: CGFloat = 0
    var left = CGPoint(x: -54, y: -14), right = CGPoint(x: 54, y: -14)
    var footL = CGPoint(x: -20, y: 0), footR = CGPoint(x: 20, y: 0)
    var tiltL: CGFloat = 0, tiltR: CGFloat = 0
    var prop = Prop.none, beat: CGFloat = 0
}

func wave(_ t: CGFloat, _ shift: CGFloat = 0) -> CGFloat { sin((t + shift) * 2 * .pi) }

/// Every row is written as one turn of a circle, so its last frame leads back
/// into its first.
let rows: [(String, Int, (CGFloat, Int) -> Pose)] = [
    ("idle", 6, { t, i in
        var p = Pose()
        p.sy = 1 + 0.022 * wave(t); p.sx = 1 - 0.014 * wave(t)
        p.left.y += 2 * wave(t, -0.1); p.right.y += 2 * wave(t, -0.1)
        p.eyes = i == 4 ? .closed : .open; p.smile = 0.5
        return p
    }),
    ("run-right", 8, { t, _ in run(t) }),
    ("run-left", 8, { t, _ in run(t) }),
    ("waving", 4, { t, _ in
        var p = Pose()
        p.lean = -3; p.smile = 1; p.eyes = .happy
        p.right = CGPoint(x: 60 + 7 * wave(t), y: 40 + 3 * wave(t, 0.25))
        p.sy = 1 + 0.02 * wave(t, 0.25)
        return p
    }),
    ("jumping", 5, { _, i in
        var p = Pose()
        p.smile = 1; p.eyes = i == 2 || i == 1 ? .happy : .open
        p.y = [0, 14, 22, 11, 0][i]
        p.sy = [0.86, 1.09, 1.0, 1.05, 0.9][i]; p.sx = [1.1, 0.95, 1.0, 0.98, 1.07][i]
        let up: CGFloat = [-10, 14, 34, 16, -8][i]
        p.left = CGPoint(x: -56, y: up); p.right = CGPoint(x: 56, y: up)
        let tuck: CGFloat = [0, 2, 9, 5, 0][i]
        p.footL.y = tuck; p.footR.y = tuck
        return p
    }),
    ("failed", 8, { t, _ in
        var p = Pose()
        p.sy = 0.93 + 0.012 * wave(t); p.sx = 1.04; p.lean = 2.5 * wave(t)
        p.eyes = .sad; p.smile = -1; p.look = CGPoint(x: 0, y: -4)
        p.left.y = -26; p.right.y = -26
        p.prop = .tear; p.beat = t
        return p
    }),
    ("waiting", 6, { t, i in
        var p = Pose()
        p.y = 1.5 * abs(wave(t / 2)); p.look = CGPoint(x: 0, y: 3); p.smile = 0.2
        p.eyes = i == 5 ? .closed : .open
        p.right = CGPoint(x: 52, y: 46 + 5 * wave(t))
        p.prop = .question; p.beat = wave(t)
        return p
    }),
    ("running", 6, { t, _ in
        var p = Pose()
        p.y = 5 + wave(t * 2); p.look = CGPoint(x: 5 * wave(t), y: 3); p.smile = 0.3
        p.left = CGPoint(x: -31, y: -37 + 5 * wave(t * 2)); p.right = CGPoint(x: 31, y: -37 - 5 * wave(t * 2))
        p.prop = .laptop; p.beat = t
        return p
    }),
    ("review", 6, { t, i in
        var p = Pose()
        p.y = 3 * abs(wave(t / 2)); p.smile = 1; p.eyes = i == 3 ? .closed : .happy
        p.left = CGPoint(x: -56, y: -6); p.right = CGPoint(x: 55, y: 20 + 3 * wave(t))
        p.prop = .tick; p.beat = wave(t)
        return p
    }),
]

func run(_ t: CGFloat) -> Pose {
    var p = Pose()
    p.lean = -7; p.look = CGPoint(x: 13, y: 0); p.smile = 0.6
    p.y = 5 * abs(wave(t)); p.sy = 1 + 0.03 * cos(t * 4 * .pi)
    p.footL = CGPoint(x: 24 * wave(t), y: max(0, 13 * wave(t, 0.25)))
    p.footR = CGPoint(x: 24 * wave(t, 0.5), y: max(0, 13 * wave(t, 0.75)))
    p.tiltL = 22 * wave(t, 0.25); p.tiltR = 22 * wave(t, 0.75)
    p.left = CGPoint(x: -36 + 20 * wave(t, 0.5), y: -18 + 6 * abs(wave(t)))
    p.right = CGPoint(x: 14 + 26 * wave(t), y: -33 + 7 * abs(wave(t)))
    return p
}

// MARK: - Drawing

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}
let ink = rgb(0x14161C), radius: CGFloat = 50, ground: CGFloat = 14

func blob(_ r: CGRect, _ corner: CGFloat) -> NSBezierPath {
    corner >= 1 ? NSBezierPath(ovalIn: r)
        : NSBezierPath(cgPath: CGPath(roundedRect: r, cornerWidth: r.width / 2 * corner, cornerHeight: r.height / 2 * corner, transform: nil))
}

func painted(_ path: NSBezierPath, _ look: Look, shine: CGPoint = CGPoint(x: -0.35, y: 0.5), line: CGFloat = 3) {
    NSGradient(colors: [rgb(look.light), rgb(look.base), rgb(look.dark)], atLocations: [0, 0.62, 1], colorSpace: .sRGB)!
        .draw(in: path, relativeCenterPosition: shine)
    rgb(look.dark).blended(withFraction: 0.35, of: .black)!.withAlphaComponent(0.75).setStroke()
    path.lineWidth = line
    path.stroke()
}

func at(_ x: CGFloat, _ y: CGFloat, turn: CGFloat = 0, _ draw: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    let m = NSAffineTransform()
    m.translateX(by: x, yBy: y); m.rotate(byDegrees: turn); m.concat()
    draw()
    NSGraphicsContext.restoreGraphicsState()
}

func line(_ width: CGFloat, _ color: NSColor, _ make: (NSBezierPath) -> Void) {
    let p = NSBezierPath()
    p.lineWidth = width; p.lineCapStyle = .round; p.lineJoinStyle = .round
    color.setStroke(); make(p); p.stroke()
}

func topper(_ look: Look, _ sway: CGFloat) {
    switch look.top {
    case .none: break
    case .sprout:
        at(0, radius - 4, turn: sway) {
            line(5, rgb(look.dark)) { $0.move(to: .zero); $0.curve(to: CGPoint(x: 1, y: 17), controlPoint1: CGPoint(x: -2, y: 6), controlPoint2: CGPoint(x: -1, y: 12)) }
            for (side, size) in [(CGFloat(-1), CGFloat(20)), (1, 25)] {
                let leaf = NSBezierPath()
                leaf.move(to: CGPoint(x: 1, y: 15))
                leaf.curve(to: CGPoint(x: side * size, y: 25), controlPoint1: CGPoint(x: side * 5, y: 29), controlPoint2: CGPoint(x: side * size * 0.7, y: 33))
                leaf.curve(to: CGPoint(x: 1, y: 15), controlPoint1: CGPoint(x: side * size * 0.8, y: 13), controlPoint2: CGPoint(x: side * 8, y: 11))
                painted(leaf, look, line: 2.5)
            }
        }
    case .flame:
        at(0, radius - 9, turn: -sway) {
            let f = NSBezierPath()
            f.move(to: CGPoint(x: -19, y: 0))
            f.curve(to: CGPoint(x: 5, y: 36), controlPoint1: CGPoint(x: -19, y: 17), controlPoint2: CGPoint(x: 0, y: 19))
            f.curve(to: CGPoint(x: 20, y: 0), controlPoint1: CGPoint(x: 18, y: 25), controlPoint2: CGPoint(x: 24, y: 13))
            f.close()
            painted(f, look, shine: CGPoint(x: 0, y: -0.6))
        }
    case .ears:
        for side in [CGFloat(-1), 1] {
            at(side * 29, radius - 17, turn: side * -14 + sway * 0.6) {
                let e = NSBezierPath()
                e.move(to: CGPoint(x: -15, y: 0))
                e.curve(to: CGPoint(x: 0, y: 31), controlPoint1: CGPoint(x: -13, y: 15), controlPoint2: CGPoint(x: -6, y: 29))
                e.curve(to: CGPoint(x: 15, y: 0), controlPoint1: CGPoint(x: 6, y: 29), controlPoint2: CGPoint(x: 13, y: 15))
                e.close()
                painted(e, look)
            }
        }
    case .antenna:
        at(0, radius - 5, turn: sway * 1.4) {
            line(5, rgb(look.dark)) { $0.move(to: .zero); $0.line(to: CGPoint(x: 0, y: 19)) }
            painted(NSBezierPath(ovalIn: CGRect(x: -8, y: 17, width: 16, height: 16)), look)
        }
    }
}

func face(_ look: Look, _ p: Pose) {
    let gap: CGFloat = 13.5
    for side in [CGFloat(-1), 1] {
        // The far eye narrows as the head turns, which is all a turn needs.
        let far = max(0, -side * p.look.x) / 13
        let x = side * (gap - far * 2.5) + p.look.x, y = 5 + p.look.y, w = 10 - 3 * far
        switch p.eyes {
        case .open:
            ink.setFill()
            NSBezierPath(roundedRect: CGRect(x: x - w / 2, y: y - 13, width: w, height: 26), xRadius: w / 2, yRadius: w / 2).fill()
            rgb(0xFFFFFF, 0.9).setFill()
            NSBezierPath(ovalIn: CGRect(x: x - w / 2 + 2, y: y + 5, width: 4, height: 4.5)).fill()
        case .closed:
            line(5, ink) { $0.move(to: CGPoint(x: x - 6, y: y)); $0.line(to: CGPoint(x: x + 6, y: y)) }
        case .happy:
            line(5.5, ink) {
                $0.move(to: CGPoint(x: x - 7, y: y - 3))
                $0.curve(to: CGPoint(x: x + 7, y: y - 3), controlPoint1: CGPoint(x: x - 4, y: y + 8), controlPoint2: CGPoint(x: x + 4, y: y + 8))
            }
        case .sad:
            ink.setFill()
            NSBezierPath(roundedRect: CGRect(x: x - 5, y: y - 9, width: 10, height: 17), xRadius: 5, yRadius: 5).fill()
            line(4, ink) { $0.move(to: CGPoint(x: x - side * 7, y: y + 18)); $0.line(to: CGPoint(x: x + side * 6, y: y + 12)) }
        case .cross:
            line(5, ink) {
                $0.move(to: CGPoint(x: x - 5, y: y - 5)); $0.line(to: CGPoint(x: x + 5, y: y + 5))
                $0.move(to: CGPoint(x: x - 5, y: y + 5)); $0.line(to: CGPoint(x: x + 5, y: y - 5))
            }
        }
        rgb(0xFF6F91, 0.26).setFill()
        NSBezierPath(ovalIn: CGRect(x: side * 29 + p.look.x * 0.7 - 7, y: p.look.y - 15, width: 14, height: 8)).fill()
    }
    guard p.smile != 0 else { return }
    let x = p.look.x * 1.05, y = -17 + p.look.y, bend = 5 * p.smile
    line(3.6, ink) {
        $0.move(to: CGPoint(x: x - 6, y: y + bend / 2))
        $0.curve(to: CGPoint(x: x + 6, y: y + bend / 2), controlPoint1: CGPoint(x: x - 3, y: y - bend), controlPoint2: CGPoint(x: x + 3, y: y - bend))
    }
}

func badge(_ x: CGFloat, _ y: CGFloat, _ fill: UInt32, _ mark: (NSBezierPath) -> Void) {
    at(x, y) {
        let disc = NSBezierPath(ovalIn: CGRect(x: -16, y: -16, width: 32, height: 32))
        rgb(fill).setFill(); disc.fill()
        rgb(0x000000, 0.35).setStroke(); disc.lineWidth = 2.5; disc.stroke()
        line(4.6, rgb(0x14161C), mark)
    }
}

func draw(_ look: Look, _ p: Pose) {
    let w = radius * look.width
    let middle = CGPoint(x: 96, y: ground + 11 + radius * p.sy + p.y)
    for (foot, turn) in [(p.footL, p.tiltL), (p.footR, p.tiltR)] {
        at(96 + foot.x, ground + foot.y + p.y * 0.85, turn: turn) {
            painted(blob(CGRect(x: -14, y: -7, width: 28, height: 19), 1), look, shine: CGPoint(x: 0, y: 0.8))
        }
    }
    func hand(_ h: CGPoint) {
        at(middle.x + h.x * look.width, middle.y + h.y) {
            painted(blob(CGRect(x: -11, y: -11, width: 22, height: 22), 1), look)
        }
    }
    let handsInFront = p.prop == .laptop
    if !handsInFront { hand(p.left) }
    at(middle.x, middle.y, turn: p.lean) {
        let m = NSAffineTransform(); m.scaleX(by: p.sx, yBy: p.sy); m.concat()
        topper(look, p.lean + 5 * p.beat)
        painted(blob(CGRect(x: -w, y: -radius, width: w * 2, height: radius * 2), look.corner), look)
        // Light from above, the way the icon is lit.
        rgb(0xFFFFFF, 0.5).setFill()
        at(-w * 0.46, radius * 0.6, turn: 32) { NSBezierPath(ovalIn: CGRect(x: -11, y: -5, width: 22, height: 10)).fill() }
        face(look, p)
    }
    switch p.prop {
    case .none: break
    case .laptop:
        at(96, ground + 3) {
            let glow = 0.24 + 0.08 * sin(p.beat * 4 * .pi)
            NSGradient(colors: [rgb(0xBFE3FF, glow), rgb(0xBFE3FF, 0)])!
                .draw(in: NSBezierPath(ovalIn: CGRect(x: -46, y: 4, width: 92, height: 50)), relativeCenterPosition: .zero)
            let lid = NSBezierPath(roundedRect: CGRect(x: -34, y: 0, width: 68, height: 32), xRadius: 7, yRadius: 7)
            NSGradient(starting: rgb(0x5A606E), ending: rgb(0x33373F))!.draw(in: lid, angle: -90)
            rgb(0x14161C).setStroke(); lid.lineWidth = 3; lid.stroke()
            rgb(0xFFFFFF, 0.85).setFill()
            NSBezierPath(ovalIn: CGRect(x: -4.5, y: 11, width: 9, height: 9)).fill()
            let base = NSBezierPath(roundedRect: CGRect(x: -43, y: -5, width: 86, height: 8), xRadius: 4, yRadius: 4)
            rgb(0x8C94A3).setFill(); base.fill(); rgb(0x14161C).setStroke(); base.lineWidth = 2.5; base.stroke()
        }
    case .tick:
        badge(middle.x + 58, middle.y + 48 + 2 * p.beat, 0x2FD6A8) {
            $0.move(to: CGPoint(x: -7, y: 0)); $0.line(to: CGPoint(x: -2, y: -6)); $0.line(to: CGPoint(x: 7.5, y: 6))
        }
    case .question:
        badge(middle.x - 46, middle.y + 56 + 2 * p.beat, 0xFFB224) {
            $0.move(to: CGPoint(x: -5, y: 4))
            $0.curve(to: CGPoint(x: 0, y: -1.5), controlPoint1: CGPoint(x: -4, y: 12), controlPoint2: CGPoint(x: 11, y: 8))
            $0.move(to: CGPoint(x: 0, y: -8)); $0.line(to: CGPoint(x: 0, y: -8.2))
        }
    case .tear:
        let fall = p.beat * 30
        rgb(0x7CC7FF, 0.95 * (1 - max(0, p.beat - 0.7) / 0.3)).setFill()
        let drop = NSBezierPath()
        let x = middle.x + 27, y = middle.y - 8 - fall
        drop.move(to: CGPoint(x: x, y: y + 11))
        drop.curve(to: CGPoint(x: x, y: y - 4), controlPoint1: CGPoint(x: x + 9, y: y), controlPoint2: CGPoint(x: x + 6, y: y - 4))
        drop.curve(to: CGPoint(x: x, y: y + 11), controlPoint1: CGPoint(x: x - 6, y: y - 4), controlPoint2: CGPoint(x: x - 9, y: y))
        drop.fill()
    }
    if handsInFront { hand(p.left); hand(p.right) } else { hand(p.right) }
}

// MARK: - Sheet

let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "pets", isDirectory: true)
for look in cast {
    let sheet = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 192 * 8, pixelsHigh: 208 * 9, bitsPerSample: 8, samplesPerPixel: 4,
                                 hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        .retagging(with: .sRGB)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: sheet)
    for (r, row) in rows.enumerated() {
        for i in 0..<row.1 {
            at(CGFloat(i) * 192, CGFloat(8 - r) * 208) {
                NSBezierPath(rect: CGRect(x: 0, y: 0, width: 192, height: 208)).addClip()
                if row.0 == "run-left" {
                    let m = NSAffineTransform(); m.translateX(by: 192, yBy: 0); m.scaleX(by: -1, yBy: 1); m.concat()
                }
                // Filling the frame the way other packs do.
                let fit = NSAffineTransform(); fit.translateX(by: 96, yBy: 0); fit.scaleX(by: 1.14, yBy: 1.14); fit.translateX(by: -96, yBy: -4); fit.concat()
                draw(look, row.2(CGFloat(i) / CGFloat(row.1), i))
            }
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    let folder = out.appendingPathComponent(look.slug, isDirectory: true)
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try! sheet.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("spritesheet.png"))
    let card = ["id": look.slug, "displayName": look.name, "description": look.about, "spritesheetPath": "spritesheet.png"]
    try! JSONSerialization.data(withJSONObject: card, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appendingPathComponent("pet.json"))
    print("\(look.name): \(folder.path)")
}

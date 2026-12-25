// Joins the parts filmed by `--film-tour` and draws what is around the notch: a
// desktop, a pointer, a line of explanation and the last card. Run it through
// scripts/make-demo.sh, which films the parts first.
//
//     demo <frames folder> "<path>/Mini Pet Agents.app" out.mp4
//     demo <frames folder> "<path>/Mini Pet Agents.app" out.png 36.5 37 38     a few moments, to look at
import AppKit
import SwiftUI

let args = CommandLine.arguments
guard args.count > 3 else { print("usage: demo <frames> <app> <out.mp4>"); exit(1) }
let folder = URL(fileURLWithPath: args[1]), resources = args[2] + "/Contents/Resources/"
let fps = 60.0, length = 39.6, filmed = 36.4, W = 1920, H = 1080
let space = CGColorSpace(name: CGColorSpace.sRGB)!

let captions: [(Double, Double, String)] = [
    (0.3, 2.3, "Your coding agents live in the notch"),
    (2.5, 4.5, "Rest the pointer on it to see how they are doing"),
    (4.7, 8.1, "Click to meet them and see what each one is doing"),
    (8.9, 10.3, "Move between them"),
    (10.5, 13.1, "When one needs your OK, it asks first"),
    (13.4, 15.4, "Say yes, and it carries on"),
    (15.9, 22.2, "Chat with any of them without leaving your work"),
    (22.6, 25.9, "See what ran, how long it took and what it cost"),
    (26.2, 30.3, "Claude sessions from your terminal show up too"),
    (30.6, 32.1, "One click takes you there"),
    (32.3, 35.5, "When one is done, it tells you"),
]
// Points from the top centre of the display.
let path: [(Double, CGFloat, CGFloat)] = [
    (0, 250, 380), (0.5, 250, 380), (1.5, 8, 17), (4.9, 8, 17), (5.9, 10, 134), (6.6, 10, 134), (7.4, 130, 446), (8.0, 130, 446),
    (8.7, 113, 134), (9.2, 113, 134), (10.2, 150, 446), (12.0, 150, 446), (13.0, 302, 388), (14.2, 302, 388), (15.5, -240, 30),
    (16.3, -240, 30), (17.0, -180, 384), (18.8, -180, 384), (19.3, 332, 384), (20.0, 332, 384), (21.0, 250, 446), (21.6, 250, 446),
    (22.4, -153, 30), (22.9, -153, 30), (23.8, 40, 446), (25.0, 40, 446), (25.9, -324, 30), (26.5, -324, 30), (27.2, -194, 127),
    (27.8, -194, 127), (28.9, 40, 446), (29.4, 40, 446), (30.2, 286, 334), (30.9, 286, 334), (32.0, 340, 452), (99, 340, 452),
]
let clicks = [4.6, 6.2, 8.8, 13.2, 16.1, 17.05, 19.4, 22.5, 26.0, 27.4, 30.4]

extension CGContext {
    func put(_ image: CGImage, _ r: CGRect) {
        saveGState()
        translateBy(x: r.minX, y: r.maxY)
        scaleBy(x: 1, y: -1)
        draw(image, in: CGRect(origin: .zero, size: r.size))
        restoreGState()
    }
}

@Sendable func canvas() -> CGContext {
    let c = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: space,
                      bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)!
    c.translateBy(x: 0, y: CGFloat(H))
    c.scaleBy(x: 2, y: -2)
    return c
}

@discardableResult
@Sendable func write(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight, _ x: CGFloat, _ y: CGFloat, alpha: CGFloat, centred: Bool = true, in c: CGContext) -> CGFloat {
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.4 * alpha)
    shadow.shadowBlurRadius = 8
    let s = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight),
                                                          .foregroundColor: NSColor.white.withAlphaComponent(alpha), .shadow: shadow])
    let width = s.size().width
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
    s.draw(at: NSPoint(x: centred ? x - width / 2 : x, y: y))
    NSGraphicsContext.restoreGraphicsState()
    return width
}

let backdrop: CGImage = {
    let c = canvas()
    func colour(_ h: Int) -> CGColor { CGColor(srgbRed: CGFloat(h >> 16) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }
    let g = CGGradient(colorsSpace: space, colors: [colour(0x3A4A6B), colour(0x6B5B7B), colour(0xC08A6A)] as CFArray, locations: [0, 0.5, 1])!
    c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 960, y: 540), options: [])
    c.setFillColor(CGColor(gray: 0, alpha: 0.28))
    c.fill(CGRect(x: 0, y: 0, width: 960, height: 33))
    var x: CGFloat = 22
    for (i, word) in ["Finder", "File", "Edit", "View", "Go"].enumerated() {
        x += write(word, 13, i == 0 ? .bold : .regular, x, 8, alpha: 0.95, centred: false, in: c) + 20
    }
    write("9:41", 13, .regular, 912, 8, alpha: 0.95, centred: false, in: c)
    return c.makeImage()!
}()
// The last card. Frames are drawn out of order, so what everybody does is worked out first.
let card = 36.0, gpu = MTLCreateSystemDefaultDevice()!, turn = NSLock()
let shader = try String(contentsOfFile: resources + "Pets.msl", encoding: .utf8)
let petPainter = try PuppetRenderer(source: shader, device: gpu)
let logoPainter = try PuppetRenderer(source: shader + String(contentsOfFile: "scripts/pets/icon.msl", encoding: .utf8), device: gpu, painter: "logo")
let farewell: [[Pose]] = LivePet.allCases.enumerated().map { i, who in
    var pet = Puppet(who, seed: UInt64(i + 2)), plan: [(Double, Act)] = [(0.95 + 0.12 * Double(i), .hop), (1.75 + 0.12 * Double(i), .wave)]
    return (0...Int((length - card) * fps)).map { n in
        if let next = plan.first, Double(n) / fps >= next.0 { pet.perform(next.1); plan.removeFirst() }
        pet.step(Float(1 / fps))
        return pet.pose
    }
}
/// The icon wakes up: the notch comes down, opens its eyes and looks along the pets. `s` is seconds.
@Sendable func waking(_ s: Double) -> Pose {
    func soft(_ from: Double, _ to: Double) -> Double { let x = min(max((s - from) / (to - from), 0), 1); return x * x * (3 - 2 * x) }
    var p = Pose()
    let fall = s <= 0 ? 1 : exp(-6.5 * s) * cos(12 * s), open = soft(0.40, 0.54) * (1 - soft(2.90, 2.96) + soft(2.99, 3.09)), down = soft(1.00, 1.20) * (1 - soft(2.45, 2.70))
    p.moveY = Float(fall > 0 ? fall : 0.45 * fall)
    p.openL = Float(open); p.openR = p.openL
    p.big = Float(1 + 0.14 * soft(0.46, 0.56) * (1 - soft(0.60, 0.95)))
    p.nod = Float(-0.34 * down); p.turn = Float(down * (-0.20 + 0.40 * soft(1.30, 2.30)))
    p.swing = Float(1.1 * exp(-2.4 * max(s - 0.1, 0)) * sin(10 * max(s - 0.1, 0)) + 0.16 * sin(2.6 * s))
    return p
}
let shots = try FileManager.default.contentsOfDirectory(atPath: folder.path).compactMap { n in Int(n.dropLast(4)).map { ($0, n) } }.sorted { $0.0 < $1.0 }

@Sendable func shot(at t: Double) -> CGImage? {
    let ms = Int(t * 1000)
    guard t < filmed, !shots.isEmpty else { return nil }
    var lo = 0, hi = shots.count - 1
    while lo < hi { let mid = (lo + hi) / 2; if shots[mid].0 < ms { lo = mid + 1 } else { hi = mid } }
    let pick = lo > 0 && ms - shots[lo - 1].0 < shots[lo].0 - ms ? lo - 1 : lo
    guard let file = CGImageSourceCreateWithURL(folder.appendingPathComponent(shots[pick].1) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(file, 0, nil), image.width > 10 else { return nil }
    return image
}

@Sendable func pointer(at t: Double) -> CGPoint {
    let i = max(1, path.firstIndex { $0.0 > t } ?? path.count - 1), a = path[i - 1], b = path[i]
    let u = min(max((t - a.0) / (b.0 - a.0), 0), 1), e = CGFloat(u * u * (3 - 2 * u))
    return CGPoint(x: 480 + a.1 + (b.1 - a.1) * e, y: a.2 + (b.2 - a.2) * e)
}

/// The session the last pet stood for: a drawing, not a real terminal.
@Sendable func terminal(at t: Double, alpha: CGFloat, in c: CGContext) {
    guard alpha > 0 else { return }
    let box = CGRect(x: 190, y: 112, width: 580, height: 318)
    c.saveGState()
    c.setAlpha(alpha)
    c.beginTransparencyLayer(auxiliaryInfo: nil)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -14), blur: 40, color: CGColor(gray: 0, alpha: 0.5))
    c.addPath(CGPath(roundedRect: box, cornerWidth: 12, cornerHeight: 12, transform: nil))
    c.setFillColor(CGColor(srgbRed: 0.09, green: 0.095, blue: 0.115, alpha: 1))
    c.fillPath()
    c.restoreGState()
    for (i, rgb) in [(1.0, 0.37, 0.34), (1.0, 0.74, 0.18), (0.16, 0.79, 0.25)].enumerated() {
        c.setFillColor(CGColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1))
        c.fillEllipse(in: CGRect(x: box.minX + 14 + CGFloat(i) * 20, y: box.minY + 10, width: 12, height: 12))
    }
    let time = 74 + Int(t - 26), dim = NSColor(white: 0.56, alpha: 1), ink = NSColor(white: 0.92, alpha: 1)
    let green = NSColor(srgbRed: 0.35, green: 0.83, blue: 0.55, alpha: 1), clay = NSColor(srgbRed: 0.87, green: 0.55, blue: 0.42, alpha: 1)
    let lines: [[(String, NSColor)]] = [
        [("~/Projects/shop ", NSColor(srgbRed: 0.5, green: 0.72, blue: 1, alpha: 1)), ("claude", ink)], [],
        [("> ", dim), ("Add a gift card field to the cart", ink)], [],
        [("● ", green), ("Update(Cart.tsx)", ink)], [("  ⎿  Added 14 lines, removed 2", dim)],
        [("● ", green), ("Bash(npm test)", ink)], [("  ⎿  Running…", dim)], [],
        [("✻ Digging… ", clay), ("(\(time / 60)m \(time % 60)s)", dim)],
    ]
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
    let title = NSAttributedString(string: "shop: claude", attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: dim])
    title.draw(at: NSPoint(x: box.midX - title.size().width / 2, y: box.minY + 8))
    for (i, line) in lines.enumerated() {
        let s = NSMutableAttributedString()
        for (text, colour) in line {
            s.append(NSAttributedString(string: text, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 14, weight: .regular), .foregroundColor: colour]))
        }
        s.draw(at: NSPoint(x: box.minX + 24, y: box.minY + 48 + CGFloat(i) * 25))
    }
    NSGraphicsContext.restoreGraphicsState()
    c.endTransparencyLayer()
    c.restoreGState()
}

func frame(_ t: Double) -> Data {
    let c = canvas()
    c.put(backdrop, CGRect(x: 0, y: 0, width: 960, height: 540))
    if t > 30.45 { terminal(at: t, alpha: CGFloat(min(1, (t - 30.45) / 0.15) * max(0, min(1, (36 - t) / 0.3))), in: c) }
    if let image = shot(at: t) {
        let w = CGFloat(image.width) / 2, h = CGFloat(image.height) / 2
        c.put(image, CGRect(x: 480 - w / 2, y: 0, width: w, height: h))
    }
    // The camera housing covers whatever is behind it.
    c.setFillColor(CGColor(gray: 0, alpha: 1))
    c.addPath(CGPath(roundedRect: CGRect(x: 387.5, y: -12, width: 185, height: 44), cornerWidth: 9, cornerHeight: 9, transform: nil))
    c.fillPath()
    for (from, to, text) in captions where t > from && t < to {
        write(text, 22, .semibold, 480, 486, alpha: CGFloat(min(1, (t - from) / 0.25, (to - t) / 0.25)), in: c)
    }
    let p = pointer(at: t)
    if let click = clicks.first(where: { t >= $0 && t < $0 + 0.4 }) {
        let u = CGFloat((t - click) / 0.4), r = 6 + 16 * u
        c.setStrokeColor(CGColor(gray: 1, alpha: 0.7 * (1 - u)))
        c.setLineWidth(2)
        c.strokeEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
    }
    if t < filmed {
        let press: CGFloat = clicks.contains { abs(t - $0) < 0.08 } ? 1.1 : 1.25
        let arrow = CGMutablePath()
        arrow.addLines(between: [(0, 0), (0, 16.5), (3.9, 12.9), (6.6, 19), (9.1, 17.9), (6.4, 11.9), (11.7, 11.9)].map { CGPoint(x: $0.0 * press, y: $0.1 * press) })
        arrow.closeSubpath()
        c.saveGState()
        c.translateBy(x: p.x, y: p.y)
        c.setShadow(offset: CGSize(width: 0, height: -2), blur: 5, color: CGColor(gray: 0, alpha: 0.4))
        c.addPath(arrow)
        c.setFillColor(CGColor(gray: 0, alpha: 1))
        c.setStrokeColor(CGColor(gray: 1, alpha: 1))
        c.setLineWidth(1.4)
        c.setLineJoin(.round)
        c.drawPath(using: .fillStroke)
        c.restoreGState()
    }
    if t > card {
        let a = CGFloat(min(1, (t - card) / 0.5)), side: CGFloat = 132, box = CGRect(x: 480 - side / 2, y: 62, width: side, height: side)
        c.setFillColor(CGColor(gray: 0.03, alpha: 0.72 * a))
        c.fill(CGRect(x: 0, y: 0, width: 960, height: 540))
        var logo = waking(t - card - 0.35)
        logo.w = Float(side * 2); logo.h = logo.w
        let pets = farewell.map { PetFit.window.pose($0[min(Int((t - card) * fps), $0.count - 1)], height: 116, in: CGSize(width: 232, height: 232), scale: 2) }
        // One at a time: they share a sheet of paper.
        let (mark, crowd) = turn.withLock { (logoPainter.picture(logo)!, pets.map { petPainter.picture($0)! }) }
        c.saveGState()
        c.setAlpha(a)
        let shape = Path(roundedRect: box, cornerRadius: side * 0.255, style: .continuous).cgPath
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -10), blur: 34, color: CGColor(gray: 0, alpha: 0.55))
        c.addPath(shape)
        c.setFillColor(CGColor(gray: 0, alpha: 1))
        c.fillPath()
        c.restoreGState()
        c.saveGState()
        c.addPath(shape)
        c.clip()
        c.put(mark, box)
        c.restoreGState()
        for (i, pet) in crowd.enumerated() { c.put(pet, CGRect(x: 422 + CGFloat(i - 2) * 104, y: 316, width: 116, height: 116)) }
        c.restoreGState()
        write("Mini Pet Agents", 34, .bold, 480, 212, alpha: a, in: c)
        write("Free and open source, for the agents you already use", 17, .medium, 480, 260, alpha: 0.8 * a, in: c)
    }
    return Data(bytes: c.data!, count: W * H * 4)
}

if args[3].hasSuffix(".png") {
    let times = args.dropFirst(4).compactMap(Double.init), rows = (times.count + 1) / 2
    let sheet = CGContext(data: nil, width: W, height: rows * H / 2, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    for (i, t) in times.enumerated() {
        let image = CGImage(width: W, height: H, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: W * 4, space: space,
                            bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue),
                            provider: CGDataProvider(data: frame(t) as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
        sheet.draw(image, in: CGRect(x: i % 2 * W / 2, y: (rows - 1 - i / 2) * H / 2, width: W / 2, height: H / 2))
    }
    let file = CGImageDestinationCreateWithURL(URL(fileURLWithPath: args[3]) as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(file, sheet.makeImage()!, nil)
    exit(CGImageDestinationFinalize(file) ? 0 : 1)
}

let silent = args[3] + ".silent.mp4"
let ffmpeg = Process(), pipe = Pipe()
ffmpeg.executableURL = URL(fileURLWithPath: "/usr/bin/env")
ffmpeg.arguments = ["ffmpeg", "-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "bgra", "-s", "\(W)x\(H)", "-r", "60", "-i", "-",
                    "-vf", "scale=out_color_matrix=bt709:out_range=tv", "-c:v", "libx264", "-preset", "medium", "-crf", "17", "-pix_fmt", "yuv420p",
                    "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709", silent]
ffmpeg.standardInput = pipe
try ffmpeg.run()
let total = Int(length * fps), batch = 8
for from in stride(from: 0, to: total, by: batch) {
    var made = [Data?](repeating: nil, count: min(batch, total - from))
    made.withUnsafeMutableBufferPointer { made in
        let made = made
        DispatchQueue.concurrentPerform(iterations: made.count) { i in autoreleasepool { made[i] = frame(Double(from + i) / fps) } }
    }
    made.forEach { pipe.fileHandleForWriting.write($0!) }
}
try pipe.fileHandleForWriting.close()
ffmpeg.waitUntilExit()
// The app's own sound for a finished pet, at the moment one finishes.
let sound = Process()
sound.executableURL = ffmpeg.executableURL
sound.arguments = ["ffmpeg", "-nostdin", "-y", "-loglevel", "error", "-i", silent, "-i", resources + "Sounds/ping-cc.mp3",
                   "-filter_complex", "[1:a]adelay=32250:all=1,apad=whole_dur=\(length)[a]", "-map", "0:v", "-map", "[a]",
                   "-c:v", "copy", "-c:a", "aac", "-b:a", "160k", "-t", "\(length)", "-movflags", "+faststart", args[3]]
try sound.run()
sound.waitUntilExit()
try? FileManager.default.removeItem(atPath: silent)
print("\(total) frames, \(length) s, exit \(ffmpeg.terminationStatus) and \(sound.terminationStatus)")

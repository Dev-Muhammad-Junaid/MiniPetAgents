// The studio: poses the pets and photographs them with Metal, in small pieces so
// the Mac stays responsive. Run it through scripts/make-pets.sh.
//
//     studio pets.metal strips <folder> <samples> [pet]    a strip for each movement, for this app
//     studio pets.metal sheet <folder> <samples> [pet]     the usual 8 by 9 sheet, for any petdex app
//     studio pets.metal family <picture.png>               everyone together, for the README
//     studio pets.metal shot <picture.png> <size> <samples> name=number ...
import AppKit
import Metal

/// Everything that can be set about a picture, in the order pets.metal expects.
let names = ["pet", "scene", "w", "h", "ox", "oy", "s0", "sn", "camX", "camY", "camZ", "camDist", "fov", "camYaw", "camPitch",
             "moveX", "moveY", "sqX", "sqY", "lean", "yaw", "roll", "eye", "open", "gazeX", "gazeY", "mouth", "blush",
             "fLx", "fLy", "fLz", "fRx", "fRy", "fRz", "armL", "armR", "e1", "e2", "e3", "e4", "e5", "e6", "prop", "glow", "time", "hue", "scale", "droop", "gloom", "badge", "badgeS", "drop", "layer", "notchW"]
let defaults: [String: Float] = ["camY": 1.08, "camDist": 11, "fov": 13.6, "camPitch": 0.10, "sqX": 1, "sqY": 1, "open": 1, "blush": 1, "scale": 1, "badgeS": 1, "e2": 1, "notchW": 0.74]

let device = MTLCreateSystemDefaultDevice()!, queue = device.makeCommandQueue()!
let args = CommandLine.arguments
let head = names.enumerated().map { "#define P_\($0.element) \($0.offset)\n" }.joined()
let library: MTLLibrary
do { library = try device.makeLibrary(source: head + String(contentsOfFile: args[1], encoding: .utf8), options: nil) }
catch { print("\(error)".prefix(2500)); exit(1) }
let pipeline = try device.makeComputePipelineState(function: library.makeFunction(name: "render")!)
let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

func render(_ w: Int, _ h: Int, _ spp: Int, _ p: [String: Float]) -> CGImage {
    let tile = 96, each = 4
    let sum = device.makeBuffer(length: w * h * 16, options: .storageModeShared)!
    memset(sum.contents(), 0, sum.length)
    for k in p.keys where !names.contains(k) { print("no such setting: \(k)"); exit(1) }
    var v = names.map { p[$0] ?? defaults[$0] ?? 0 }
    func set(_ n: String, _ x: Int) { v[names.firstIndex(of: n)!] = Float(x) }
    set("w", w); set("h", h)
    var last: MTLCommandBuffer?
    for s in stride(from: 0, to: spp, by: each) {
        for y in stride(from: 0, to: h, by: tile) { for x in stride(from: 0, to: w, by: tile) {
            set("ox", x); set("oy", y); set("s0", s); set("sn", min(each, spp - s))
            let b = queue.makeCommandBuffer()!, e = b.makeComputeCommandEncoder()!
            e.setComputePipelineState(pipeline)
            e.setBytes(v, length: v.count * 4, index: 0)
            e.setBuffer(sum, offset: 0, index: 1)
            e.dispatchThreads(MTLSize(width: min(tile, w - x), height: min(tile, h - y), depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
            e.endEncoding(); b.commit(); last = b
        } }
        last?.waitUntilCompleted()
        if let error = last?.error { print("gpu: \(error)"); exit(1) }
    }
    let f = sum.contents().bindMemory(to: SIMD4<Float>.self, capacity: w * h)
    var px = [UInt16](repeating: 0, count: w * h * 4)
    func gamma(_ x: Float) -> Float { x <= 0.0031308 ? 12.92 * x : 1.055 * pow(x, 1 / 2.4) - 0.055 }
    for i in 0..<w * h {
        let c = f[i] / Float(spp), a = min(max(c.w, 0), 1)
        for k in 0..<3 { px[i * 4 + k] = UInt16(min(max(a > 0 ? gamma(min(max(c[k] / a, 0), 1)) * a : 0, 0), 1) * 65535) }
        px[i * 4 + 3] = UInt16(a * 65535)
    }
    return px.withUnsafeMutableBytes { raw in
        CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 16, bytesPerRow: w * 8, space: srgb,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue)!.makeImage()!
    }
}
func save(_ image: CGImage, _ path: String) {
    let file = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(file, image, nil); CGImageDestinationFinalize(file)
}

// MARK: Movement

let pets = ["pip", "moss", "ember", "iris", "bolt"]
/// The usual sheet has eight columns. The smooth set has as many frames as a movement deserves,
/// at rates that divide evenly into 60 and 120 Hz, so no frame is shown longer than the next.
let states: [(name: String, plain: Int, smooth: Int, fps: Double)] = [
    ("idle", 6, 30, 12), ("runRight", 8, 20, 30), ("runLeft", 8, 20, 30), ("waving", 4, 18, 20), ("jumping", 5, 20, 30),
    ("failed", 8, 24, 12), ("waiting", 6, 22, 15), ("running", 6, 20, 15), ("review", 6, 22, 20)]

/// Where everything is at one moment of a movement. `t` runs from 0 to 1 and ends where it began.
func pose(_ pet: Int, _ state: String, _ t: Float) -> [String: Float] {
    let tau = 2 * Float.pi
    func osc(_ k: Float, _ at: Float = 0) -> Float { sin(tau * (k * t + at)) }
    func bump(_ c: Float, _ w: Float) -> Float { var d = abs(t - c); d = min(d, 1 - d); return d < w ? 0.5 + 0.5 * cos(.pi * d / w) : 0 }
    var p: [String: Float] = ["pet": Float(pet), "fov": 15.0, "camY": 1.18, "mouth": 1, "time": tau * t, "gazeX": 0.12, "scale": pet == 1 ? 0.93 : 1]
    func squash(_ y: Float) { p["sqY"] = y; p["sqX"] = 1 / y.squareRoot() }
    // Ears, leaves, flame, hem, aerial: they swing, stream in the wind and hang when sad.
    func loose(_ swing: Float, wind: Float = 0, droop: Float = 0) {
        switch pet {
        case 0: p["e1"] = 0.06 * swing - 0.22 * wind + 0.10 * droop; p["e3"] = 0.05 * swing - 0.34 * wind
        case 1: p["e1"] = 0.09 * swing + 0.34 * wind; p["droop"] = droop
        case 2: p["e1"] = 0.06 * swing - 0.44 * wind + 0.46 * droop; p["e4"] = abs(wind); p["e5"] = wind > 0 ? 1 : 0; p["e2"] = 1 + 0.045 * osc(2, 0.1) - 0.27 * droop - 0.10 * abs(wind)
        case 3: p["e5"] = swing; p["e1"] = 0.62 * droop + 0.20 * abs(wind)
        default: p["e1"] = 0.07 * swing - 0.26 * wind + 0.34 * droop
        }
    }
    let float: Float = pet == 0 ? 1 : 0                                   // Pip never touches the ground
    switch state {
    case "idle":
        loose(osc(1)); squash(1 + 0.016 * osc(1, 0.25)); p["moveY"] = float * (0.05 + 0.045 * osc(1))
        p["open"] = 1 - bump(0.667, 0.075); p["gazeX"] = 0.12 + 0.14 * osc(1, 0.15)
        if pet == 3 { p["e3"] = 0.30 * bump(0.32, 0.09) }
        if pet == 0 { p["roll"] = 0.045 * osc(2); p["moveX"] = 0.03 * osc(2) }
    case "runRight", "runLeft":
        let way: Float = state == "runRight" ? 1 : -1
        loose(0.5 * osc(2), wind: way); p["yaw"] = 0.56 * way; p["lean"] = 0.14 * way; p["gazeX"] = 0.16 * way; p["mouth"] = 2
        let stride: Float = pet == 3 ? 0.20 : 0.34; p["fLz"] = stride * osc(1); p["fRz"] = -stride * osc(1); p["fLy"] = 0.18 * max(0, osc(1, 0.25)); p["fRy"] = 0.18 * max(0, -osc(1, 0.25))
        p["moveY"] = 0.05 + 0.05 * osc(2, 0.05); squash(1 + 0.040 * osc(2, 0.15))
    case "waving":
        loose(osc(1)); let left = pet == 3; p[left ? "armL" : "armR"] = 0.82 + 0.18 * osc(2); p["roll"] = (0.05 + 0.02 * osc(1)) * (left ? -1 : 1); p["mouth"] = 2; squash(1 + 0.014 * osc(2)); p["moveY"] = float * 0.06
    case "jumping":
        let u = min(max((t - 0.20) / 0.60, 0), 1), air = sin(.pi * u)
        loose(0, droop: u > 0 && u < 1 ? -0.25 * cos(.pi * u) : 0); let height: Float = [0.15, 0.24, 0.15, 0.36, 0.14][pet]       // the tall ones would leave the frame
        p["moveY"] = height * 4 * u * (1 - u) + float * 0.05
        squash(1 - 0.17 * bump(0.11, 0.11) + 0.07 * air - 0.15 * bump(0.90, 0.10))
        p["armL"] = 0.95 * air; p["armR"] = 0.95 * air; p["mouth"] = 2; if u > 0.25 && u < 0.80 { p["eye"] = 1 }
        p["fLy"] = -0.05 * air; p["fRy"] = -0.05 * air
    case "failed":
        loose(0.5 * osc(1), droop: 1); squash(0.90 + 0.012 * osc(1)); p["eye"] = pet == 4 ? 3 : 2; p["gazeY"] = -0.45; p["gazeX"] = 0.14 * osc(1); p["mouth"] = 3
        p["gloom"] = 0.7; p["roll"] = 0.025 * osc(1); p["blush"] = 0; p["drop"] = 0.02 + 0.96 * t
    case "waiting":
        loose(osc(1)); p["eye"] = 4; p["gazeY"] = 0.32; p["gazeX"] = -0.10; p["mouth"] = 4; if pet != 3 { p["armR"] = 0.90 + 0.10 * osc(2) }
        p["badge"] = 1; p["badgeS"] = 1 + 0.07 * osc(2); p["moveY"] = 0.02 + 0.02 * osc(2, 0.25) + float * 0.05; squash(1 + 0.016 * osc(2)); p["roll"] = 0.04 * osc(1)
    case "running":
        loose(osc(1)); p["prop"] = 1; p["glow"] = 0.95 + 0.12 * osc(3); p["gazeX"] = 0.42 * osc(1); p["gazeY"] = -0.55; p["open"] = 0.90
        squash(1 - 0.013 * (0.5 + 0.5 * osc(4))); p["lean"] = 0.012 * osc(1); p["moveY"] = float * 0.06
    default:
        loose(osc(1)); p["eye"] = 1; p["mouth"] = 2; p["badge"] = 2; p["badgeS"] = 1 + 0.06 * osc(2)
        let up = abs(osc(1)); p["moveY"] = 0.09 * up + float * 0.04; squash(1 + 0.045 * (up - 0.45)); p["armL"] = 0.80 + 0.14 * osc(2); p["armR"] = 0.80 + 0.14 * osc(2, 0.5)
    }
    return p
}

// MARK: Commands

let began = Date(), cell = (w: 192, h: 208), folder = args[3]           // where the pictures go
func frame(_ pet: Int, _ state: String, _ i: Int, of count: Int, _ samples: Int) -> CGImage {
    autoreleasepool { render(cell.w, cell.h, samples, pose(pet, state, Float(i) / Float(count))) }
}
func canvas(_ cols: Int, _ rows: Int) -> CGContext {
    CGContext(data: nil, width: cell.w * cols, height: cell.h * rows, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}
func chosen(_ at: Int) -> [(offset: Int, element: String)] { pets.enumerated().filter { args.count <= at || args[at] == $0.element } }

switch args[2] {
case "strips":
    for (n, pet) in chosen(5) {
        let home = "\(folder)/\(pet)/smooth"; var moves: [String: Any] = [:]
        try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        for s in states {
            let c = canvas(s.smooth, 1)
            for i in 0..<s.smooth { c.draw(frame(n, s.name, i, of: s.smooth, Int(args[4])!), in: CGRect(x: i * cell.w, y: 0, width: cell.w, height: cell.h)) }
            save(c.makeImage()!, "\(home)/\(s.name).png")
            moves[s.name] = ["strip": s.name + ".webp", "frames": s.smooth, "fps": s.fps]
        }
        let info: [String: Any] = ["displayName": pet.capitalized, "animations": moves]
        try JSONSerialization.data(withJSONObject: info, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: home + "/pet.json"))
    }
case "sheet":
    for (n, pet) in chosen(5) {
        let c = canvas(8, 9)
        for (row, s) in states.enumerated() { for i in 0..<s.plain {
            c.draw(frame(n, s.name, i, of: s.plain, Int(args[4])!), in: CGRect(x: i * cell.w, y: (8 - row) * cell.h, width: cell.w, height: cell.h))
        } }
        try FileManager.default.createDirectory(atPath: "\(folder)/\(pet)", withIntermediateDirectories: true)
        save(c.makeImage()!, "\(folder)/\(pet)/spritesheet.png")
    }
case "family":
    let w = 1600, h = 560, c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: w, height: h), cornerWidth: 44, cornerHeight: 44, transform: nil)); c.setFillColor(CGColor(gray: 0.055, alpha: 1)); c.fillPath()
    func write(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight, _ gray: CGFloat, _ x: CGFloat, _ y: CGFloat) {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: NSColor(white: gray, alpha: 1)]))
        c.textPosition = CGPoint(x: x - CTLineGetTypographicBounds(line, nil, nil, nil) / 2, y: y); CTLineDraw(line, c)
    }
    let scenes: [(state: String, at: Float, says: String)] = [("running", 0.10, "working"), ("waving", 0.14, "saying hello"), ("waiting", 0.12, "needs you"), ("review", 0.20, "all done"), ("jumping", 0.52, "pleased")]
    for (i, s) in scenes.enumerated() {
        let x = 800 + CGFloat(i - 2) * 300
        c.draw(render(cell.w * 2, cell.h * 2, 64, pose(i, s.state, s.at)), in: CGRect(x: x - 150, y: 150, width: 300, height: 325))
        write(pets[i].capitalized, 34, .semibold, 1, x, 92); write(s.says, 24, .regular, 0.56, x, 52)
    }
    save(c.makeImage()!, args[3])
default:
    var p: [String: Float] = [:]
    for pair in args.dropFirst(6) { let k = pair.split(separator: "="); p[String(k[0])] = Float(k[1])! }
    let n = Int(args[4])!, c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.draw(render(n, n, Int(args[5])!, p), in: CGRect(x: 0, y: 0, width: n, height: n)); save(c.makeImage()!, args[3])
}
print(String(format: "%.1f s", Date().timeIntervalSince(began)))

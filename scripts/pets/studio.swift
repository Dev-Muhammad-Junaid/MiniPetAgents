// The studio: every picture this repository needs of the pets, made by the same
// code that draws them in the app. Run it through scripts/make-pets.sh.
//
//     studio sheet <folder> [pet]                  the usual 8 by 9 sheet, for any app that shows petdex pets
//     studio icon <folder>                         the layers of the app's icon
//     studio family <picture.webp>                 everyone together, for the README. A .png is one still picture
//     studio pose <picture.png> <size> name=number ...     one picture with any setting of Pose, `icon=1` for the icon
//     studio film <picture.png> <pet,pet|all> "rest>work@0.4>done@1.5" [seconds] [size]
//                                                  frames side by side, to judge a movement by eye
//     studio movie <film.mp4>                      the close-up film, see movie.swift
import AppKit
import Metal

@main struct Studio {
    static let args = Array(CommandLine.arguments.dropFirst())
    static let shader = (try? String(contentsOfFile: "app/MiniPetAgents/Pets.msl", encoding: .utf8)) ?? ""
    static let device = MTLCreateSystemDefaultDevice()!

    static func main() throws {
        guard args.count > 1 else { return print("studio sheet|icon|family|pose|film|movie …  see scripts/pets/studio.swift") }
        guard PuppetRenderer.settings(in: shader) == Pose.names else { print("Pose is not the same in Pets.msl and Puppet.swift."); exit(1) }
        switch args[0] {
        case "sheet": for who in LivePet.allCases where args.count < 3 || args[2] == who.name { try sheet(who, in: args[1]) }
        case "icon": try icon(in: args[1])
        case "family": try family()
        case "film": try film()
        case "movie": try movie()
        default: try pose()
        }
    }

    static func painter(_ name: String = "portrait") throws -> PuppetRenderer {
        let icon = name == "logo" ? try String(contentsOfFile: "scripts/pets/icon.msl", encoding: .utf8) : ""
        return try PuppetRenderer(source: shader + icon, device: device, painter: name)
    }
    static func canvas(_ w: Int, _ h: Int) -> CGContext {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: PuppetRenderer.colors, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }
    static func save(_ image: CGImage, _ path: String) {
        let file = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(file, image, nil)
        guard CGImageDestinationFinalize(file) else { print("could not write \(path)"); exit(1) }
    }

    // MARK: What ships

    /// The rows of a sheet, how many frames each has, and what the pet does there.
    static let rows: [(act: Act, frames: Int)] = [(.rest, 6), (.walk(1), 8), (.walk(-1), 8), (.wave, 4), (.hop, 5), (.fail, 8), (.ask, 6), (.work, 6), (.done, 6)]

    static func sheet(_ who: LivePet, in folder: String) throws {
        let draw = try painter(), cell = (w: 192, h: 208), c = canvas(cell.w * 8, cell.h * 9)
        for (y, row) in rows.enumerated() {
            for (x, pose) in Puppet.loop(who, row.act, count: row.frames).enumerated() {
                let placed = PetFit.window.pose(pose, height: CGFloat(cell.h), in: CGSize(width: cell.w, height: cell.h), scale: 1)
                c.draw(draw.picture(placed)!, in: CGRect(x: x * cell.w, y: (8 - y) * cell.h, width: cell.w, height: cell.h))
            }
        }
        try FileManager.default.createDirectory(atPath: "\(folder)/\(who.name)", withIntermediateDirectories: true)
        save(c.makeImage()!, "\(folder)/\(who.name)/spritesheet.png")
    }

    /// The notch and the ground behind it, by day and by night. AppIcon.icon/icon.json puts them together.
    static func icon(in folder: String) throws {
        let draw = try painter("logo")
        for (name, layer, night) in [("notch-day", 1, 0), ("notch-night", 1, 1), ("ground-day", 2, 0), ("ground-night", 2, 1)] {
            var p = Pose(); p.w = 1024; p.h = 1024; p.pet = Float(layer); p.gloom = Float(night)
            save(draw.picture(p)!, "\(folder)/\(name).png")
        }
    }

    /// Everyone at something else, over and over. One picture, or a moving one if its name ends in .webp.
    static func family() throws {
        let draw = try painter(), w = 1600, h = 560, rate: Float = 20, size: CGFloat = 360
        let scenes: [(who: LivePet, act: Act, says: String)] = [(.pip, .work, "working"), (.moss, .wave, "says hello"), (.ember, .ask, "needs you"), (.iris, .done, "all done"), (.bolt, .sleep, "asleep")]
        let turns = scenes.map { Puppet.loop($0.who, $0.act, count: Int($0.act.period * rate)) }
        func picture(_ n: Int) -> CGContext {
            let c = canvas(w, h)
            c.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: w, height: h), cornerWidth: 44, cornerHeight: 44, transform: nil))
            c.setFillColor(CGColor(srgbRed: 0.055, green: 0.055, blue: 0.063, alpha: 1)); c.fillPath()
            for (i, scene) in scenes.enumerated() {
                let x = 800 + CGFloat(i - 2) * 300, pose = PetFit.window.pose(turns[i][n % turns[i].count], height: size, in: CGSize(width: size, height: size), scale: 1)
                c.draw(draw.picture(pose)!, in: CGRect(x: x - size / 2, y: 128, width: size, height: size))
                write(scene.who.name.capitalized, 34, .semibold, CGColor(gray: 1, alpha: 1), x, 92, c); write(scene.says, 24, .regular, CGColor(gray: 0.56, alpha: 1), x, 52, c)
            }
            return c
        }
        guard args[1].hasSuffix(".webp") else { return save(picture(27).makeImage()!, args[1]) }
        // The slowest of them takes 4.8 seconds, and every other act fits into that.
        let film = try Film(to: args[1], width: w, height: h, rate: Int(rate))
        for n in 0..<96 { film.add(picture(n)) }
        try film.finish()
    }

    static func write(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight, _ ink: CGColor, _ x: CGFloat, _ y: CGFloat, _ c: CGContext) {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: NSColor(cgColor: ink)!]))
        c.textPosition = CGPoint(x: x - CTLineGetTypographicBounds(line, nil, nil, nil) / 2, y: y); CTLineDraw(line, c)
    }

    // MARK: To look at

    static func pose() throws {
        let size = Float(args[2])!, unit = size / 2.6
        var p = Pose(); p.w = size; p.h = size; p.unit = unit; p.atX = size / 2; p.atY = size - 1.12 * unit
        var isIcon = false
        for pair in args.dropFirst(3) {
            let k = pair.split(separator: "=").map(String.init)
            if k[0] == "icon" { isIcon = true; continue }
            guard k.count == 2, let i = Pose.names.firstIndex(of: k[0]), let x = Float(k[1]) else { print("no such setting: \(pair)"); exit(1) }
            p[i] = x
        }
        save(try painter(isIcon ? "logo" : "portrait").picture(p)!, args[1])
    }

    static func film() throws {
        let acts: [String: Act] = ["rest": .rest, "work": .work, "ask": .ask, "done": .done, "fail": .fail, "wave": .wave, "hop": .hop, "sleep": .sleep, "held": .held,
                                   "flung": .flung, "right": .walk(1), "left": .walk(-1), "dashRight": .dash(1), "dashLeft": .dash(-1)]
        let cues = args[3].split(separator: ">").map { part -> (Act, Float) in
            let k = part.split(separator: "@")
            guard let act = acts[String(k[0])] else { print("no such act: \(k[0]). There are \(acts.keys.sorted().joined(separator: ", "))"); exit(1) }
            return (act, k.count > 1 ? Float(k[1]) ?? 0 : 0)
        }
        let draw = try painter(), length = args.count > 4 ? Float(args[4])! : 3, size = args.count > 5 ? Int(args[5])! : 170, across = 12
        var pictures: [CGImage] = []
        for who in LivePet.allCases where args[2] == "all" || args[2].split(separator: ",").contains(Substring(who.name)) {
            var puppet = Puppet(who, doing: cues[0].0, seed: 11), t: Float = 0, next = 1, shot: Float = 0
            while t < length {
                while next < cues.count, t >= cues[next].1 { puppet.perform(cues[next].0); next += 1 }
                if t >= shot - 1e-4 { pictures.append(draw.picture(PetFit.window.pose(puppet.pose, height: CGFloat(size), in: CGSize(width: size, height: size), scale: 1))!); shot += 1 / Float(across) }
                puppet.step(1 / 60); t += 1 / 60
            }
        }
        let down = (pictures.count + across - 1) / across, c = canvas(size * across, size * down)
        c.setFillColor(CGColor(gray: 0.05, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: size * across, height: size * down))
        for (i, picture) in pictures.enumerated() { c.draw(picture, in: CGRect(x: size * (i % across), y: size * (down - 1 - i / across), width: size, height: size)) }
        save(c.makeImage()!, args[1])
        print("\(pictures.count) frames, \(across) to a second, one row is one second")
    }
}

/// Pictures in, a film out. The name says what kind.
final class Film {
    private let ffmpeg = Process(), pipe = Pipe()
    init(to path: String, width: Int, height: Int, rate: Int) throws {
        ffmpeg.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        ffmpeg.arguments = ["ffmpeg", "-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "rgba", "-s", "\(width)x\(height)", "-r", "\(rate)", "-i", "-"]
            + (path.hasSuffix(".webp") ? ["-c:v", "libwebp_anim", "-q:v", "70", "-compression_level", "4", "-loop", "0", "-pix_fmt", "yuva420p", path]
               // A little grain, or soft grounds would show steps.
               : ["-vf", "noise=alls=3:allf=t,scale=out_color_matrix=bt709:out_range=tv", "-c:v", "libx264", "-preset", "medium", "-crf", "17", "-pix_fmt", "yuv420p",
                  "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709", "-movflags", "+faststart", path])
        ffmpeg.standardInput = pipe
        try ffmpeg.run()
    }
    func add(_ c: CGContext) { pipe.fileHandleForWriting.write(Data(bytesNoCopy: c.data!, count: c.bytesPerRow * c.height, deallocator: .none)) }
    func finish() throws {
        try pipe.fileHandleForWriting.close(); ffmpeg.waitUntilExit()
        guard ffmpeg.terminationStatus == 0 else { print("ffmpeg could not make the film"); exit(1) }
    }
}

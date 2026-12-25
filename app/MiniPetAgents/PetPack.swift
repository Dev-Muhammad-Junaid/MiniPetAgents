import AppKit
import ImageIO

/// Sprite-sheet states as shipped by every petdex pack (rows 0–8 in order).
/// We only use what the spritesheet actually provides — no synthetic
/// rotations, mirroring or extra transforms. Direction-of-travel is handled
/// by swapping between `.runRight` and `.runLeft` rows, not by flipping.
enum PetState: String, CaseIterable {
    case idle       // row 0 — 6 frames, default rest pose
    case runRight   // row 1 — 8 frames, walking right
    case runLeft    // row 2 — 8 frames, walking left
    case waving     // row 3 — 4 frames, "hi" wave
    case jumping    // row 4 — 5 frames, jump pose
    case failed     // row 5 — 8 frames, error / sad reaction
    case waiting    // row 6 — 6 frames, thinking / agent busy
    case running    // row 7 — 6 frames, faster sprint
    case review     // row 8 — 6 frames, examining / tool use

    /// Accept a few legacy / alternate spellings from older pet.json files
    /// or pre-refactor code paths. Anything unknown falls back to `.idle`
    /// at the call site.
    static func resolve(_ raw: String) -> PetState? {
        let key = raw.lowercased()
        if let direct = allCases.first(where: { $0.rawValue.lowercased() == key }) { return direct }
        switch key {
        case "walk", "walking":             return .runRight
        case "run":                         return .running
        case "sleep", "sleeping":           return .idle
        case "think", "thinking":           return .waiting
        case "talking", "talk", "talker":   return .waving
        case "happy", "celebrate", "hop":   return .jumping
        case "sad", "error":                return .failed
        case "working", "tool", "tooluse":  return .review
        case "wave":                        return .waving
        case "jump":                        return .jumping
        case "run-right", "run_right":      return .runRight
        case "run-left", "run_left":        return .runLeft
        default: return nil
        }
    }
}

/// On-disk pet pack as installed by `npx petdex install <slug>` into
/// `~/.codex/pets/<slug>/`. Each pack is `pet.json` + `spritesheet.{webp,png}`.
struct PetPack {
    let slug: String
    let folderURL: URL
    let metadata: PetMetadata
    let frames: [PetState: [NSImage]]
    /// First frame from idle (or any state) — useful for previews.
    let previewFrame: NSImage?

    /// Load a pack from a folder. Returns nil if `pet.json` or the
    /// spritesheet are missing or unreadable.
    static func load(from folderURL: URL) -> PetPack? {
        if let pack = smoothPack(from: folderURL) { return pack }
        let fm = FileManager.default
        let slug = folderURL.lastPathComponent

        let metaURL = folderURL.appendingPathComponent("pet.json")
        guard fm.fileExists(atPath: metaURL.path),
              let data = try? Data(contentsOf: metaURL) else {
            NSLog("PetPack: missing pet.json in \(folderURL.path)")
            return nil
        }

        let metadata: PetMetadata
        do {
            metadata = try PetMetadata.decode(from: data, slug: slug)
        } catch {
            NSLog("PetPack: failed to decode pet.json for \(slug): \(error)")
            return nil
        }

        guard let sheetURL = sheetURL(in: folderURL) else {
            NSLog("PetPack: no spritesheet found in \(folderURL.path)")
            return nil
        }

        guard let sheet = PetPack.loadImage(at: sheetURL) else {
            NSLog("PetPack: failed to decode spritesheet at \(sheetURL.path)")
            return nil
        }

        let frames = PetPack.slice(sheet: sheet, metadata: metadata)
        let preview = frames[.idle]?.first ?? frames.values.compactMap { $0.first }.first

        return PetPack(slug: slug, folderURL: folderURL,
                       metadata: metadata, frames: frames, previewFrame: preview)
    }

    /// Our own pets carry a second set of pictures, one for each movement, with
    /// several times the frames. The usual sheet stays beside them, for other
    /// apps that read the same folder.
    static func smoothFolder(in folder: URL) -> URL? {
        let smooth = folder.appendingPathComponent("smooth", isDirectory: true)
        return FileManager.default.fileExists(atPath: smooth.appendingPathComponent("pet.json").path) ? smooth : nil
    }

    private static func smoothPack(from folderURL: URL) -> PetPack? {
        guard let folder = smoothFolder(in: folderURL), let info = metadata(in: folder) else { return nil }
        let states = PetState.allCases, lock = NSLock()
        var frames: [PetState: [NSImage]] = [:]
        DispatchQueue.concurrentPerform(iterations: states.count) { i in
            guard let row = cut([states[i]], of: info, in: folder)[states[i]] else { return }
            let images = row.frames.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
            lock.withLock { frames[states[i]] = images }
        }
        guard frames.count == states.count else { return nil }
        return PetPack(slug: folderURL.lastPathComponent, folderURL: folderURL,
                       metadata: info, frames: frames, previewFrame: frames[.idle]?.first)
    }

    /// The first resting frame, for lists of pets. Loading the whole pet for it
    /// would keep every movement in memory for the sake of a thumbnail.
    static func preview(from folderURL: URL) -> NSImage? {
        guard let frame = rows([.idle], from: folderURL)[.idle]?.frames.first else { return nil }
        return NSImage(cgImage: frame, size: NSSize(width: frame.width, height: frame.height))
    }

    /// Some movements of a pet, each frame copied into a bitmap of its own. A
    /// cropped image keeps the whole decoded sheet alive behind it, 11 MB per
    /// pet, and the notch only ever needs a row or two.
    static func rows(_ states: [PetState], from folderURL: URL) -> [PetState: (frames: [CGImage], fps: Double)] {
        if let folder = smoothFolder(in: folderURL), let info = metadata(in: folder) {
            let found = cut(states, of: info, in: folder)
            if found.count == Set(states).count { return found }
        }
        return metadata(in: folderURL).map { cut(states, of: $0, in: folderURL) } ?? [:]
    }

    /// What another app would see of one of our own pets.
    static func usualRows(of slug: String) -> [PetState: (frames: [CGImage], fps: Double)] {
        guard let folder = Welcome.folder(of: slug), let info = metadata(in: folder) else { return [:] }
        return cut(PetState.allCases, of: info, in: folder)
    }

    private static func metadata(in folder: URL) -> PetMetadata? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("pet.json")) else { return nil }
        return try? PetMetadata.decode(from: data, slug: folder.lastPathComponent)
    }

    private static func cut(_ states: [PetState], of info: PetMetadata, in folder: URL) -> [PetState: (frames: [CGImage], fps: Double)] {
        var out: [PetState: (frames: [CGImage], fps: Double)] = [:]
        lazy var sheet = sheetURL(in: folder).flatMap(loadImage(at:))
        for state in states {
            guard let anim = info.animations[state] else { continue }
            // A movement has either a picture of its own or a place in the sheet.
            let strip = anim.strip.flatMap { decodeImageIO(at: folder.appendingPathComponent($0)) }
            guard let picture = anim.strip == nil ? sheet : strip else { continue }
            let cols = anim.strip == nil ? info.gridCols : anim.frames.count, rows = anim.strip == nil ? info.rows(of: picture) : 1
            guard cols > 0, rows > 0 else { continue }
            let w = picture.width / cols, h = picture.height / rows
            guard w > 0, h > 0 else { continue }
            let frames = anim.frames.compactMap { i -> CGImage? in
                let row = i / cols, col = i % cols
                guard row < rows,
                      let cell = picture.cropping(to: CGRect(x: col * w, y: row * h, width: w, height: h)),
                      let canvas = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                                | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
                canvas.draw(cell, in: CGRect(x: 0, y: 0, width: w, height: h))
                return canvas.makeImage()
            }
            if !frames.isEmpty { out[state] = (frames, anim.fps) }
        }
        return out
    }

    /// The spec recommends webp; png is accepted too.
    static func sheetURL(in folder: URL) -> URL? {
        ["spritesheet.webp", "spritesheet.png", "sprite.webp", "sprite.png"]
            .map { folder.appendingPathComponent($0) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// macOS Sonoma has built-in WebP via ImageIO, but WebP decode is
    /// noticeably slower than PNG. We cache the decoded sheet as
    /// `spritesheet.cached.png` next to the source and reuse it on
    /// subsequent launches when the source hasn't changed.
    private static func loadImage(at url: URL) -> CGImage? {
        let isWebP = url.pathExtension.lowercased() == "webp"
        let cacheURL = url.deletingPathExtension().appendingPathExtension("cached.png")
        let fm = FileManager.default

        // Try cache first.
        if isWebP, fm.fileExists(atPath: cacheURL.path) {
            let srcDate = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
            let cacheDate = (try? fm.attributesOfItem(atPath: cacheURL.path))?[.modificationDate] as? Date
            if let s = srcDate, let c = cacheDate, c >= s,
               let cached = decodeImageIO(at: cacheURL) {
                return cached
            }
        }

        guard let img = decodeImageIO(at: url) ?? decodeViaNSImage(at: url) else { return nil }

        // Persist a PNG cache for next launch (fire-and-forget; the user
        // already has the decoded image in hand for this run).
        if isWebP {
            DispatchQueue.global(qos: .utility).async { writePNG(img, to: cacheURL) }
        }
        return img
    }

    private static func decodeImageIO(at url: URL) -> CGImage? {
        // Decode now and keep the result. Otherwise every frame cropped from the
        // sheet decodes the whole sheet again.
        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, options) else { return nil }
        return img
    }

    private static func decodeViaNSImage(at url: URL) -> CGImage? {
        guard let ns = NSImage(contentsOf: url),
              let tiff = ns.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.cgImage
    }

    private static func writePNG(_ image: CGImage, to url: URL) {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, image, nil)
        _ = CGImageDestinationFinalize(dest)
    }

    /// Crop the spritesheet into per-state frame arrays based on metadata.
    private static func slice(sheet: CGImage, metadata: PetMetadata) -> [PetState: [NSImage]] {
        var result: [PetState: [NSImage]] = [:]
        let cols = metadata.gridCols
        let rows = metadata.rows(of: sheet)
        guard cols > 0, rows > 0 else { return result }

        let frameW = sheet.width / cols
        let frameH = sheet.height / rows
        guard frameW > 0, frameH > 0 else { return result }

        for (state, anim) in metadata.animations {
            var images: [NSImage] = []
            for frameIdx in anim.frames {
                let row = frameIdx / cols
                let col = frameIdx % cols
                guard row < rows && col < cols else { continue }
                let rect = CGRect(x: col * frameW, y: row * frameH, width: frameW, height: frameH)
                if let cropped = sheet.cropping(to: rect) {
                    let img = NSImage(cgImage: cropped, size: NSSize(width: frameW, height: frameH))
                    images.append(img)
                }
            }
            if !images.isEmpty { result[state] = images }
        }
        return result
    }
}

// MARK: - Metadata

/// Decoded `pet.json`. The petdex spec is somewhat loose — we accept a few
/// common shapes and normalize to a fixed structure here.
struct PetMetadata {
    let displayName: String
    let credit: String?
    /// A line about the pet, for the screen where pets are added.
    var about: String? = nil
    let gridCols: Int          // recommended 8
    let gridRows: Int          // recommended 9
    /// Whether the file says how many rows there are, or we assumed the usual nine.
    var saysRows = true
    let animations: [PetState: PetAnimation]

    /// Some of petdex's taller sheets, eleven rows, come with a file that doesn't
    /// say so. The picture does: every cell is 192 by 208.
    func rows(of sheet: CGImage) -> Int {
        guard !saysRows, gridCols > 0 else { return gridRows }
        let looks = Double(sheet.height) / (Double(sheet.width) / Double(gridCols) * 208 / 192)
        return abs(looks - 11) < 0.05 ? 11 : gridRows
    }

    static func decode(from data: Data, slug: String) throws -> PetMetadata {
        let json = try JSONSerialization.jsonObject(with: data, options: [])
        guard let root = json as? [String: Any] else {
            throw NSError(domain: "PetPack", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "pet.json root is not an object"])
        }

        let displayName = (root["name"] as? String)
            ?? (root["displayName"] as? String)
            ?? slug

        let credit = root["credit"] as? String ?? root["author"] as? String

        // Grid: try `grid: {cols, rows}`, then `cols`/`rows`, then petdex's own
        // sizes: 8x9, or 8x11 for sheets marked as version 2. Reading a newer
        // sheet as nine rows cuts every pet in the wrong place.
        var cols = 8
        var rows = (root["spriteVersionNumber"] as? Int) == 2 ? 11 : 9
        if let grid = root["grid"] as? [String: Any] {
            cols = (grid["cols"] as? Int) ?? cols
            rows = (grid["rows"] as? Int) ?? rows
        } else {
            cols = (root["cols"] as? Int) ?? (root["columns"] as? Int) ?? cols
            rows = (root["rows"] as? Int) ?? rows
        }

        // Animations: dictionary keyed by state name.
        let animsRaw = (root["animations"] as? [String: Any])
            ?? (root["states"] as? [String: Any])
            ?? [:]

        var animations: [PetState: PetAnimation] = [:]
        for (key, value) in animsRaw {
            guard let state = PetState.resolve(key) else { continue }
            if let anim = PetAnimation.decode(value: value, defaultRow: animations.count, cols: cols) {
                animations[state] = anim
            }
        }

        // If pet.json has no animations dict (the petdex CLI ships pets
        // without one — see https://github.com/crafter-station/petdex
        // `src/lib/pet-states.ts`), fall back to the canonical petdex spec.
        // CRITICAL: each row's animation length is NOT `cols` — only the
        // first N cells of each row are real frames, the rest are blank
        // padding. Looping through the blank trailing cells is what caused
        // the "sprite goes invisible at end of loop" bug.
        if animations.isEmpty {
            // (state, row, frameCount, durationMs) — verbatim from petdex spec.
            let canonical: [(PetState, Int, Int, Double)] = [
                (.idle,     0, 6, 1100),
                (.runRight, 1, 8, 1060),
                (.runLeft,  2, 8, 1060),
                (.waving,   3, 4, 700),
                (.jumping,  4, 5, 840),
                (.failed,   5, 8, 1220),
                (.waiting,  6, 6, 1010),
                (.running,  7, 6, 820),
                (.review,   8, 6, 1030),
            ]
            for (state, row, count, durationMs) in canonical where row < rows {
                let frames = (0..<min(count, cols)).map { row * cols + $0 }
                let fps = Double(count) * 1000.0 / durationMs
                animations[state] = PetAnimation(frames: frames, fps: fps)
            }
        }

        let saysRows = root["spriteVersionNumber"] != nil || root["rows"] != nil || (root["grid"] as? [String: Any])?["rows"] != nil
        return PetMetadata(displayName: displayName, credit: credit, about: root["description"] as? String,
                           gridCols: cols, gridRows: rows, saysRows: saysRows, animations: animations)
    }
}

struct PetAnimation {
    /// Absolute frame indices into the spritesheet (row-major).
    let frames: [Int]
    /// Frames per second.
    let fps: Double
    /// A picture of its own for this movement, frames side by side, instead of
    /// a place in the shared sheet.
    var strip: String? = nil

    /// More than any real pet has. A damaged file must not ask for a billion.
    private static let mostFrames = 600

    static func decode(value: Any, defaultRow: Int, cols: Int) -> PetAnimation? {
        // Shape A: { row: 0, frames: 8, fps: 8 }
        if let obj = value as? [String: Any] {
            let fps = (obj["fps"] as? Double) ?? 8
            if let strip = obj["strip"] as? String, let count = obj["frames"] as? Int, (1...mostFrames).contains(count) {
                // The name only: a pet's pictures are in the pet's own folder.
                return PetAnimation(frames: Array(0..<count), fps: fps, strip: (strip as NSString).lastPathComponent)
            }
            if let frameList = obj["frameIndices"] as? [Int] {
                return PetAnimation(frames: frameList, fps: fps)
            }
            if let row = obj["row"] as? Int, let count = obj["frames"] as? Int, (0...mostFrames).contains(row), (1...mostFrames).contains(count) {
                let frames = (0..<count).map { row * cols + $0 }
                return PetAnimation(frames: frames, fps: fps)
            }
            if let from = obj["from"] as? Int, let to = obj["to"] as? Int, (0...10_000).contains(from), (from...from + mostFrames).contains(to) {
                return PetAnimation(frames: Array(from...to), fps: fps)
            }
        }
        // Shape B: [0, 1, 2, 3] — bare frame array.
        if let arr = value as? [Int] {
            return PetAnimation(frames: arr, fps: 8)
        }
        return nil
    }
}

// MARK: - Animator

/// Drives a CALayer's `contents` from a `PetPack`'s frame arrays.
final class SpriteAnimator {
    private let pack: PetPack
    private weak var layer: CALayer?
    /// 60Hz tick driving frame advancement. Timer is more predictable than
    /// CVDisplayLink across screens / GPU power states and we don't need
    /// vsync precision for sprite-sheet animation.
    private var timer: Timer?
    private var currentFrames: [NSImage] = []
    private var currentFps: Double = 8
    private var frameIndex: Int = 0
    private var lastFrameTime: CFTimeInterval = 0
    /// Current animation state (drives static-hold vs timed advance vs walk sync).
    private(set) var currentState: PetState = .idle
    /// The frame currently on screen. Used for alpha hit testing so a click
    /// can fall through the transparent parts of the sprite without having to
    /// screen-capture the window back off the compositor.
    var currentFrameImage: NSImage? {
        guard currentFrames.indices.contains(frameIndex) else { return nil }
        return currentFrames[frameIndex]
    }
    /// When false, we hold a single frame (no rapid cycling — avoids idle "blinks").
    private var advanceFramesWithTimer = true

    /// `.idle` ticks slowly; everything else uses the FPS declared in pet.json.
    /// Nothing is held statically anymore — we use the provided sprite frames.
    private static let slowLoopStates: Set<PetState> = [.idle]
    private static let slowLoopFps: Double = 3

    init(pack: PetPack, layer: CALayer) {
        self.pack = pack
        self.layer = layer
        startTimer()
    }

    deinit {
        timer?.invalidate()
    }

    func play(state: PetState) {
        currentState = state
        let frames = pack.frames[state] ?? pack.frames[.idle] ?? []
        guard !frames.isEmpty else { return }
        currentFrames = frames
        currentFps = pack.metadata.animations[state]?.fps
            ?? pack.metadata.animations[.idle]?.fps
            ?? 8
        frameIndex = 0
        lastFrameTime = CACurrentMediaTime()

        // A few resting frames look nervous at full speed. A smooth pet has
        // enough of them to breathe at its own pace.
        if Self.slowLoopStates.contains(state), pack.metadata.animations[state]?.strip == nil {
            currentFps = min(currentFps, Self.slowLoopFps)
        }
        advanceFramesWithTimer = true
        applyCurrentFrame()
    }

    private func applyCurrentFrame() {
        guard let layer = layer, !currentFrames.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contents = currentFrames[frameIndex]
        CATransaction.commit()
    }

    private func startTimer() {
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        // Common mode so timer keeps firing during menu tracking / scroll.
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        guard advanceFramesWithTimer, !currentFrames.isEmpty, currentFps > 0 else { return }
        let now = CACurrentMediaTime()
        let interval = 1.0 / currentFps
        if now - lastFrameTime >= interval {
            frameIndex = (frameIndex + 1) % currentFrames.count
            lastFrameTime = now
            applyCurrentFrame()
        }
    }
}


// MARK: - Sprite hit geometry

/// Pure geometry for "did the pointer land on the drawn pet, or on the
/// transparent gap around it". Split out of `WalkerCharacter` so it can be
/// exercised headlessly — this is the app's core interaction and a sign error
/// here silently breaks every click and drag.
enum SpriteHitGeometry {
    /// Map a point in sprite-layer coordinates (origin bottom-left) to a pixel
    /// in the frame image (origin top-left), mirroring
    /// `contentsGravity = .resizeAspect`: scale to fit, centre the remainder.
    /// Returns nil when the point falls in the letterbox margin.
    static func imagePixel(forLayerPoint point: CGPoint,
                           imageWidth: Int, imageHeight: Int,
                           layerSize: CGSize) -> (x: Int, y: Int)? {
        guard imageWidth > 0, imageHeight > 0,
              layerSize.width > 0, layerSize.height > 0 else { return nil }
        let scale = min(layerSize.width / CGFloat(imageWidth),
                        layerSize.height / CGFloat(imageHeight))
        let drawnW = CGFloat(imageWidth) * scale
        let drawnH = CGFloat(imageHeight) * scale
        let localX = point.x - (layerSize.width - drawnW) / 2
        let localY = point.y - (layerSize.height - drawnH) / 2
        guard localX >= 0, localY >= 0, localX < drawnW, localY < drawnH else { return nil }
        return (min(imageWidth - 1, max(0, Int(localX / scale))),
                min(imageHeight - 1, max(0, Int((drawnH - localY) / scale))))
    }

    /// Read one pixel's alpha by drawing the image into a 1x1 ARGB context
    /// positioned so the wanted pixel lands on the context's only slot.
    static func alpha(of image: CGImage, x: Int, yFromTop: Int) -> CGFloat? {
        var pixel: [UInt8] = [0, 0, 0, 0]
        guard let ctx = CGContext(data: &pixel, width: 1, height: 1,
                                  bitsPerComponent: 8, bytesPerRow: 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.draw(image, in: CGRect(x: CGFloat(-x),
                                   y: CGFloat(-(image.height - 1 - yFromTop)),
                                   width: CGFloat(image.width),
                                   height: CGFloat(image.height)))
        return CGFloat(pixel[3]) / 255.0
    }

    /// Alpha of the drawn sprite at a layer point. 0 in the letterbox margin.
    static func alpha(of image: CGImage, atLayerPoint point: CGPoint,
                      layerSize: CGSize) -> CGFloat {
        guard let px = imagePixel(forLayerPoint: point,
                                  imageWidth: image.width, imageHeight: image.height,
                                  layerSize: layerSize) else { return 0 }
        return alpha(of: image, x: px.x, yFromTop: px.y) ?? 0
    }

    /// True when a frame is entirely transparent. petdex rows are padded to the
    /// sheet width, and looping through that padding is what made pets blink
    /// out of existence at the end of a cycle.
    static func isBlank(_ image: CGImage, samples: Int = 24) -> Bool {
        let w = image.width, h = image.height
        guard w > 0, h > 0 else { return true }
        for iy in 0..<samples {
            for ix in 0..<samples {
                let x = w * ix / samples, y = h * iy / samples
                if let a = alpha(of: image, x: x, yFromTop: y), a > 0.12 { return false }
            }
        }
        return true
    }
}

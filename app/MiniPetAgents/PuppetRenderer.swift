import CoreGraphics
import Foundation
import Metal

/// Draws a `Pose` with the graphics card. Used by the app, and by scripts/pets/studio.swift.
///
/// Pets.msl is compiled when the app starts, which takes a fraction of a second
/// once and next to nothing afterwards: macOS keeps the result. It means nobody
/// needs Xcode's separate Metal download to build this project.
final class PuppetRenderer {
    let device: MTLDevice
    let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    static let format = MTLPixelFormat.bgra8Unorm
    static let colors = CGColorSpace(name: CGColorSpace.sRGB)!

    /// `painter` is the function that colours a pixel. The studio has one more, for the app's icon.
    init(source: String, device: MTLDevice, painter: String = "portrait") throws {
        self.device = device
        guard let queue = device.makeCommandQueue() else { throw CocoaError(.featureUnsupported) }
        self.queue = queue
        let library = try device.makeLibrary(source: source, options: nil)
        let plan = MTLRenderPipelineDescriptor()
        plan.vertexFunction = library.makeFunction(name: "corners")
        plan.fragmentFunction = library.makeFunction(name: painter)
        plan.colorAttachments[0].pixelFormat = Self.format
        pipeline = try device.makeRenderPipelineState(descriptor: plan)
    }

    /// Add one picture to a batch of work. The texture is `pose.w` by `pose.h` pixels.
    func draw(_ pose: Pose, into texture: MTLTexture, with work: MTLCommandBuffer) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let paint = work.makeRenderCommandEncoder(descriptor: pass) else { return }
        paint.setRenderPipelineState(pipeline)
        withUnsafeBytes(of: pose) { paint.setFragmentBytes($0.baseAddress!, length: $0.count, index: 0) }
        paint.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        paint.endEncoding()
    }

    private var spare: (texture: MTLTexture, copy: MTLBuffer)?

    /// Draw now and wait for it.
    func picture(_ pose: Pose) -> CGImage? {
        let w = Int(pose.w), h = Int(pose.h), row = (w * 4 + 255) & ~255
        guard w > 0, h > 0 else { return nil }
        if spare?.texture.width != w || spare?.texture.height != h {
            let plan = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.format, width: w, height: h, mipmapped: false)
            plan.usage = .renderTarget
            plan.storageMode = .private
            spare = device.makeTexture(descriptor: plan).flatMap { t in device.makeBuffer(length: row * h, options: .storageModeShared).map { (t, $0) } }
        }
        guard let (texture, copy) = spare, let work = queue.makeCommandBuffer() else { return nil }
        draw(pose, into: texture, with: work)
        guard let mover = work.makeBlitCommandEncoder() else { return nil }
        mover.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: w, height: h, depth: 1),
                   to: copy, destinationOffset: 0, destinationBytesPerRow: row, destinationBytesPerImage: row * h)
        mover.endEncoding()
        work.commit()
        work.waitUntilCompleted()
        guard work.status == .completed else { return nil }
        return CGContext(data: copy.contents(), width: w, height: h, bitsPerComponent: 8, bytesPerRow: row, space: Self.colors,
                         bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?.makeImage()
    }

    /// The settings a shader asks for, in order, to compare with `Pose`.
    static func settings(in source: String) -> [String] {
        guard let body = source.components(separatedBy: "struct Pose {").dropFirst().first?.components(separatedBy: "\n};").first else { return [] }
        return body.split(separator: "\n").flatMap { line -> [String] in
            let code = line.components(separatedBy: "//")[0].trimmingCharacters(in: .whitespaces)
            guard code.hasPrefix("float "), code.hasSuffix(";") else { return [] }
            return code.dropFirst(6).dropLast().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        }
    }
}

/// How a pet stands in the space it is given, as shares of the height of that space.
struct PetFit {
    /// The height, counted in body units.
    var units: CGFloat
    /// How far up the ground is.
    var ground: CGFloat
    /// How far the picture may reach beyond every edge: room for a jump, a paw or a badge.
    var spill: CGFloat
    /// The same in whole points, so that a picture fits the display's pixels.
    func margin(_ height: CGFloat) -> CGFloat { (height * spill).rounded() }

    /// In the notch, where nothing is cut off.
    static let snug = PetFit(units: 2.15, ground: 0.055, spill: 0.40)
    /// In a window of its own on the desktop, or a cell of a sprite sheet, where everything has to fit inside.
    static let window = PetFit(units: 2.90, ground: 0.065, spill: 0)

    /// Fills in the size and place, for a picture of `pixels` that shows a space `height` points high at `scale`,
    /// and `margin` points around it. `seen` is how high that space looks on the display.
    func pose(_ pose: Pose, height: CGFloat, margin: CGFloat = 0, in pixels: CGSize, scale: CGFloat, seen: CGFloat? = nil) -> Pose {
        var p = pose
        let unit = height * scale / units
        p.w = Float(pixels.width); p.h = Float(pixels.height); p.unit = Float(unit)
        p.atX = p.w / 2
        p.atY = Float(pixels.height - (margin + ground * height) * scale - 0.90 * unit)
        // Small pets need larger eyes, and a badge that can still be read.
        let small = Float(min(max((20.5 - (seen ?? height) / units) / 8.4, 0), 1))
        p.big *= 1 + 0.26 * small; p.badgeS *= 1 + 0.45 * small
        // The tall ones jump less high where there is no room for it.
        if let who = LivePet(rawValue: Int(p.pet)) {
            let room = Float(units * (1 - ground + spill)) - 0.05 - (who.top + 0.90) * 1.15 - (who == .ember ? 0.10 : 0)
            p.moveY *= min(max(room / 0.50, 0), 1)
        }
        return p
    }
}

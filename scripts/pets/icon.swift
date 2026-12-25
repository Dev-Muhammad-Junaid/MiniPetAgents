// Cuts a picture to the Mac's icon shape: soft corners, a thin light edge and a
// shadow, on Apple's 1024 grid with the tile at 824.
//
//     icon <picture.png> <out.png> <size>
import SwiftUI
let a = CommandLine.arguments, art = NSImage(contentsOfFile: a[1])!.cgImage(forProposedRect: nil, context: nil, hints: nil)!, out = a[2], n = CGFloat(Double(a[3])!)
let c = CGContext(data: nil, width: Int(n), height: Int(n), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
c.interpolationQuality = .high; c.scaleBy(x: n / 1024, y: n / 1024)
let r = CGRect(x: 100, y: 100, width: 824, height: 824), shape = RoundedRectangle(cornerRadius: 185.4, style: .continuous).path(in: r).cgPath
// The shadow falls from the finished tile. Drawing it from a black shape
// underneath would leave a dark line around the edge.
c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -10 * n / 1024), blur: 24 * n / 1024, color: CGColor(gray: 0, alpha: 0.32))
c.beginTransparencyLayer(auxiliaryInfo: nil); c.addPath(shape); c.clip(); c.draw(art, in: r); c.endTransparencyLayer(); c.restoreGState()
c.saveGState(); c.addPath(shape); c.clip()
c.addPath(shape.copy(strokingWithWidth: 7, lineCap: .round, lineJoin: .round, miterLimit: 1)); c.clip()
let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [CGColor(gray: 1, alpha: 0.42), CGColor(gray: 1, alpha: 0.10), CGColor(gray: 1, alpha: 0.22)] as CFArray, locations: [0, 0.5, 1])!
c.drawLinearGradient(g, start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 100), options: []); c.restoreGState()
let f = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(f, c.makeImage()!, nil); CGImageDestinationFinalize(f)

// Draws the menu bar mark: the cat from the icon as one flat shape, which macOS
// tints. An eye is two pixels wide at the smallest size.
//
//     menubar <MenuBarIcon.imageset>
import AppKit
let out = CommandLine.arguments[1]
for (scale, name) in [(1, "bubble-icon.png"), (2, "bubble-icon@2x.png"), (3, "bubble-icon@3x.png")] {
    let n = 18 * scale, c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: CGFloat(scale), y: CGFloat(scale)); c.setFillColor(CGColor(gray: 0, alpha: 1)); c.setStrokeColor(CGColor(gray: 0, alpha: 1)); c.setLineJoin(.round); c.setLineWidth(1.6)
    c.fillEllipse(in: CGRect(x: 1.2, y: 1.6, width: 15.6, height: 12.2))
    for side in [-1.0, 1.0] {                                              // an ear is a triangle with a rounded tip
        let ear = CGMutablePath(); ear.move(to: CGPoint(x: 9 + side * 6.75, y: 8.6)); ear.addLine(to: CGPoint(x: 9 + side * 6.1, y: 15.4)); ear.addLine(to: CGPoint(x: 9 + side * 1.9, y: 12.4)); ear.closeSubpath()
        c.addPath(ear); c.drawPath(using: .fillStroke)
    }
    c.setBlendMode(.clear)
    for x in [6.35, 11.65] { c.fillEllipse(in: CGRect(x: x - 1.05, y: 5.4, width: 2.1, height: 4.4)) }
    let f = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out + "/" + name) as CFURL, "public.png" as CFString, 1, nil)!; CGImageDestinationAddImage(f, c.makeImage()!, nil); CGImageDestinationFinalize(f)
}

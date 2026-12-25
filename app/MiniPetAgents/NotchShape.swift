import SwiftUI

/// The shelf's outline: flush with the top edge, where two small concave
/// corners let it flow out of the bezel, and rounded with continuous curvature
/// at the bottom, the way the housing itself is.
///
/// It draws itself at `size`, centred at the top of a much larger area. Growing
/// it is then only a change of outline. Were it the size of its frame instead,
/// every frame of an animation would lay out everything inside it again.
struct NotchShape: Shape {
    var size: CGSize
    var ear: CGFloat
    var radius: CGFloat
    var topInset: CGFloat = 0
    /// Rounded all the way round, for a shelf that hangs free of the top edge.
    var isFree = false
    /// What the content is trimmed to: the same edges, without the ears.
    var isTrim = false

    var animatableData: AnimatablePair<CGSize.AnimatableData, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(size.animatableData, AnimatablePair(ear, radius)) }
        set {
            size.animatableData = newValue.first
            ear = newValue.second.first
            radius = newValue.second.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let body = CGRect(x: rect.midX - size.width / 2, y: rect.minY + topInset,
                          width: max(0, size.width), height: max(0, size.height))
        guard body.width > 0, body.height > 0 else { return Path() }
        let r = min(radius, body.height / 2, body.width / 2)
        if isFree { return Path(roundedRect: body, cornerRadius: r, style: .continuous) }
        if isTrim {
            // A plain rounded rectangle that starts above the edge, which the
            // window server can trim to by itself. Any other outline needs a
            // mask drawn for every frame.
            return Path(roundedRect: CGRect(x: body.minX, y: body.minY - r, width: body.width, height: body.height + r),
                        cornerRadius: r, style: .continuous)
        }
        return Self.outline(body, ear: ear, radius: r)
    }

    /// `rect` is the shelf's body. The ears are drawn outside it, so its width
    /// is always the width the layout asked for.
    static func outline(_ rect: CGRect, ear: CGFloat, radius r: CGFloat) -> Path {
        let e = min(ear, rect.height / 2)
        var path = Path(roundedRect: rect,
                        cornerRadii: RectangleCornerRadii(topLeading: 0, bottomLeading: r,
                                                          bottomTrailing: r, topTrailing: 0),
                        style: .continuous)
        guard e > 0.5 else { return path }
        // Overlap the body by half a point so no hairline shows at the join.
        // Both ears run clockwise like the body: overlapping shapes drawn in
        // opposite directions cancel out, and leave a hairline of their own.
        path.move(to: CGPoint(x: rect.minX - e, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + 0.5, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + 0.5, y: rect.minY + e))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + e))
        path.addQuadCurve(to: CGPoint(x: rect.minX - e, y: rect.minY),
                          control: CGPoint(x: rect.minX, y: rect.minY))
        path.closeSubpath()
        path.move(to: CGPoint(x: rect.maxX + e, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + e),
                          control: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - 0.5, y: rect.minY + e))
        path.addLine(to: CGPoint(x: rect.maxX - 0.5, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

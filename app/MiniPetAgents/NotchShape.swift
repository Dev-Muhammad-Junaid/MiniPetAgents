import SwiftUI

/// The shelf's outline: flush with the top edge, where two small concave
/// corners let it flow out of the bezel, and rounded with continuous curvature
/// at the bottom, the way the housing itself is.
struct NotchShape: Shape {
    var ear: CGFloat
    var radius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(ear, radius) }
        set { ear = newValue.first; radius = newValue.second }
    }

    /// `rect` is the shelf's body. The ears are drawn outside it, so its width
    /// is always the width the layout asked for.
    func path(in rect: CGRect) -> Path {
        guard rect.width > 0, rect.height > 0 else { return Path() }
        let r = min(radius, rect.height / 2, rect.width / 2)
        let e = min(ear, rect.height / 2)
        var path = Path(roundedRect: rect,
                        cornerRadii: RectangleCornerRadii(topLeading: 0, bottomLeading: r,
                                                          bottomTrailing: r, topTrailing: 0),
                        style: .continuous)
        guard e > 0.5 else { return path }
        // Overlap the body by half a point so no hairline shows at the join.
        path.move(to: CGPoint(x: rect.minX - e, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.minY + e),
                          control: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + 0.5, y: rect.minY + e))
        path.addLine(to: CGPoint(x: rect.minX + 0.5, y: rect.minY))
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

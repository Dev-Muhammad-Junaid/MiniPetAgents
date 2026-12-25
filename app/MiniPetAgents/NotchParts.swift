import SwiftUI

// Small pieces shared by every mode of the notch.

/// A line glyph for each provider, drawn by us. Vendor logos are trademarks and
/// at this size five full-colour badges would fight with the status colours.
struct ProviderGlyph: Shape {
    let provider: AgentProvider

    func path(in rect: CGRect) -> Path {
        var p = Path()
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x / 24 * rect.width, y: rect.minY + y / 24 * rect.height)
        }
        switch provider {
        case .claude:
            p.move(to: at(12, 3.5)); p.addLine(to: at(19.5, 12)); p.addLine(to: at(12, 20.5))
            p.addLine(to: at(4.5, 12)); p.closeSubpath()
        case .codex:
            p.move(to: at(5, 7)); p.addLine(to: at(10.5, 12)); p.addLine(to: at(5, 17))
            p.move(to: at(13, 17.5)); p.addLine(to: at(19.5, 17.5))
        case .cursor:
            p.move(to: at(6, 4)); p.addLine(to: at(19, 12.2)); p.addLine(to: at(12.8, 13.6))
            p.addLine(to: at(9.6, 19.6)); p.closeSubpath()
        case .copilot:
            p.addRoundedRect(in: CGRect(origin: at(3.5, 7.5), size: CGSize(width: rect.width * 7.6 / 24, height: rect.height * 9 / 24)),
                             cornerSize: CGSize(width: rect.width * 3.4 / 24, height: rect.height * 3.4 / 24))
            p.addRoundedRect(in: CGRect(origin: at(12.9, 7.5), size: CGSize(width: rect.width * 7.6 / 24, height: rect.height * 9 / 24)),
                             cornerSize: CGSize(width: rect.width * 3.4 / 24, height: rect.height * 3.4 / 24))
        case .gemini:
            p.move(to: at(12, 3.5))
            p.addQuadCurve(to: at(20.5, 12), control: at(13, 11))
            p.addQuadCurve(to: at(12, 20.5), control: at(13, 13))
            p.addQuadCurve(to: at(3.5, 12), control: at(11, 13))
            p.addQuadCurve(to: at(12, 3.5), control: at(11, 11))
        case .opencode:
            p.addRect(CGRect(origin: at(6, 4), size: CGSize(width: rect.width * 12 / 24, height: rect.height * 16 / 24)))
            p.addRect(CGRect(origin: at(10.2, 10.6), size: CGSize(width: rect.width * 3.6 / 24, height: rect.height * 5.2 / 24)))
        }
        return p
    }
}

/// The app's mark, as on its icon: the notch, awake. The eyes are holes, because
/// the menu bar only looks at how opaque a picture is.
enum AppMark {
    /// In a square of 24 with y pointing down. Straight edges fall on whole pixels at 18 points.
    static let path: CGPath = {
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x / 1.5, y: y / 1.5) }
        let body = CGMutablePath()
        body.move(to: at(1, 2))
        body.addQuadCurve(to: at(5, 6), control: at(5, 2))
        body.addArc(tangent1End: at(5, 23), tangent2End: at(12, 23), radius: 7 / 1.5)
        body.addArc(tangent1End: at(31, 23), tangent2End: at(31, 16), radius: 7 / 1.5)
        body.addLine(to: at(31, 6))
        body.addQuadCurve(to: at(35, 2), control: at(31, 2))
        body.closeSubpath()
        let tail = CGMutablePath()
        tail.move(to: at(25, 20))
        tail.addArc(center: at(29, 27), radius: 4 / 1.5, startAngle: .pi, endAngle: -0.3, clockwise: true)
        let eyes = CGMutablePath()
        for x in [12.0, 21.5] { eyes.addEllipse(in: CGRect(origin: at(x - 2.75, 7.5), size: CGSize(width: 5.5 / 1.5, height: 9.5 / 1.5))) }
        return body.union(tail.copy(strokingWithWidth: 4 / 1.5, lineCap: .round, lineJoin: .round, miterLimit: 4)).subtracting(eyes)
    }()
}

struct PetMark: View {
    var size: CGFloat = 15

    private struct Mark: Shape {
        func path(in rect: CGRect) -> Path {
            Path(AppMark.path).applying(CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: rect.width / 24, y: rect.height / 24))
        }
    }

    var body: some View {
        Mark().frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// The provider's mark on a dark disc at the pet's shoulder.
struct Sigil: View {
    let provider: AgentProvider
    let tint: Color
    var size: CGFloat = 30

    var body: some View {
        ProviderGlyph(provider: provider)
            .stroke(tint, style: StrokeStyle(lineWidth: size > 20 ? 1.6 : 1.2, lineCap: .round, lineJoin: .round))
            .frame(width: size * 0.6, height: size * 0.6)
            .frame(width: size, height: size)
            .background(Circle().fill(Color(hex: 0x0B0B0D)))
            .overlay(Circle().strokeBorder(tint, lineWidth: size > 20 ? 1.5 : 1))
            .accessibilityHidden(true)
    }
}

/// Something that moves on its own without costing the app anything: the pulse
/// is a Core Animation loop.
struct PulseDot: NSViewRepresentable {
    let tint: NSColor
    let isPulsing: Bool

    final class DotView: NSView {
        override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; setAccessibilityElement(false) }
        required init?(coder: NSCoder) { fatalError("not used") }
        override func layout() { super.layout(); layer?.cornerRadius = min(bounds.width, bounds.height) / 2 }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> DotView { DotView() }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: DotView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }

    func updateNSView(_ view: DotView, context: Context) {
        view.layer?.backgroundColor = tint.cgColor
        guard isPulsing else { view.layer?.removeAnimation(forKey: "pulse"); return }
        guard view.layer?.animation(forKey: "pulse") == nil else { return }
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 1
        pulse.toValue = 0.4
        pulse.duration = 0.95
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        pulse.isRemovedOnCompletion = false
        view.layer?.add(pulse, forKey: "pulse")
    }
}

/// How long a turn has run and what it used. Ticks once a second while the
/// turn is live, and only while it is on screen.
struct TurnMeta: View {
    let startedAt: Date?
    let endedAt: Date?
    let usage: TurnUsage?
    var spelledOut = false

    var body: some View {
        if let startedAt {
            if let endedAt {
                text(endedAt.timeIntervalSince(startedAt))
            } else {
                TimelineView(.periodic(from: startedAt, by: 1)) { context in
                    text(NotchMotion.clock(context.date).timeIntervalSince(startedAt))
                }
            }
        }
    }

    private func text(_ seconds: TimeInterval) -> some View { Text(line(seconds)).accessibilityLabel(Self.said(seconds, usage)) }

    /// In whole words, for VoiceOver: "3 minutes, 4 seconds, 22,104 tokens, $0.28".
    static func said(_ seconds: TimeInterval, _ usage: TurnUsage?) -> String {
        var parts = [Duration.seconds(max(0, seconds.rounded(.down))).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))]
        if let t = usage?.tokens, t > 0 { parts.append("\(t.formatted()) tokens") }
        if let c = usage?.costUSD, c > 0 { parts.append(c < 0.01 ? "less than a cent" : TurnUsage.money(c)) }
        return parts.joined(separator: ", ")
    }

    private func line(_ seconds: TimeInterval) -> String {
        var parts = [shortDuration(seconds)]
        if let t = usage?.tokens, t > 0 { parts.append(TurnUsage.compact(t) + (spelledOut ? " tokens" : "")) }
        if let c = usage?.costUSD, c > 0 { parts.append(TurnUsage.money(c)) }
        return parts.joined(separator: " · ")
    }
}

/// Status as colour, symbol and word together.
struct StatusChip: View {
    let status: PetStatus

    var body: some View {
        HStack(spacing: 5) {
            // A tick would be read as "selected".
            Image(systemName: status.symbol).font(.system(size: 9, weight: .bold)).accessibilityHidden(true)
            Text(status.label.lowercased()).font(.system(size: 11, weight: .semibold))
        }
        .foregroundStyle(status.color)
        .padding(.horizontal, 9)
        .frame(height: 21)
        .background(Capsule(style: .circular).fill(status.color.opacity(0.12)))
        .overlay(Capsule(style: .circular).strokeBorder(status.color.opacity(0.3), lineWidth: 1))
    }
}

struct PillButtonStyle: ButtonStyle {
    enum Kind { case primary, quiet }
    var kind: Kind = .quiet
    @State private var isHovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(height: 30)
            .foregroundStyle(kind == .primary ? Color.black : NotchTheme.ink)
            .background(Capsule(style: .circular).fill(fill))
            .overlay(Capsule(style: .circular).strokeBorder(NotchTheme.hairline, lineWidth: kind == .primary ? 0 : 1))
            .contentShape(Capsule(style: .circular))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .onHover { isHovering = $0 }
    }

    private var fill: Color {
        kind == .primary ? Color.white.opacity(isHovering ? 1 : 0.92)
                         : NotchTheme.pill.opacity(isHovering ? 1 : 0.55)
    }
}

/// A round icon button in the panel's top row. Drawn at 30 pt, which is above
/// Apple's 28 pt default for the Mac and workable on a touch screen.
struct IconButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 30
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.42, weight: .medium))
                .foregroundStyle(isHovering ? NotchTheme.ink : NotchTheme.muted)
                .frame(width: size, height: size)
                .background(Circle().fill(isHovering ? NotchTheme.pill : .clear))
                .overlay(Circle().strokeBorder(NotchTheme.hairline, lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

extension View {
    /// The raised card every body sits on.
    func notchCard() -> some View {
        let shape = RoundedRectangle(cornerRadius: NotchTheme.cardRadius, style: .continuous)
        return background { shape.fill(NotchTheme.card).edged(shape) }
    }

    /// An outline for what otherwise stands out by its shade alone. Only there
    /// for anyone who has turned on Increase Contrast. Where the corners take up
    /// the whole height, a continuous one leaves a stray line at each end.
    func edged(_ shape: some InsettableShape) -> some View { modifier(Edge(shape: shape)) }

    /// Read once and as this. Text that can be selected is there twice otherwise.
    func spoken(_ text: String) -> some View {
        accessibilityElement(children: .ignore).accessibilityAddTraits(.isStaticText).accessibilityLabel(text)
    }
}

private struct Edge<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content.overlay { if contrast == .increased { shape.strokeBorder(NotchTheme.hairline, lineWidth: 1).allowsHitTesting(false) } }
    }
}

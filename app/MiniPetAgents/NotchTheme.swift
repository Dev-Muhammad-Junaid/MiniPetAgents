import SwiftUI
import AppKit

/// Direction A, "Obsidian": every colour, size and curve the notch uses.
///
/// The values are the ones in the approved design file. They live in one place
/// so a screen can be checked against the design by reading one file, and so a
/// view never carries a number of its own that quietly drifts from it.
enum NotchTheme {

    // MARK: Ground

    /// Pure black, always. The panel only reads as part of the hardware while
    /// it is exactly the colour of the camera housing.
    static let ground = Color.black
    static let card = Color(hex: 0x141416)
    static let cardRaised = Color(hex: 0x1C1C1F)
    static let track = Color(hex: 0x121215)
    static let pill = Color(hex: 0x26262B)
    /// #2A2A2E. This, `inkSoft` and `muted` are in the asset catalogue, where each
    /// has a lighter value for anyone who has turned on Increase Contrast.
    static let hairline = Color("NotchHairline")

    // MARK: Ink

    static let ink = Color.white
    /// #C9C9CF
    static let inkSoft = Color("NotchInkSoft")
    /// #8A8A8E: 5.3:1 on the card and 6.1:1 on the ground, so it passes at body size.
    static let muted = Color("NotchMuted")

    // MARK: Sizes

    static let panelRadius: CGFloat = 26
    static let cardRadius: CGFloat = 24
    static let heroSize: CGFloat = 84
    static let heroRing: CGFloat = 102
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

// MARK: - Status

/// What a pet is doing, as the user needs to understand it.
///
/// One vocabulary for the whole notch: each status has a colour, a symbol, a
/// word and a sprite row, so colour never carries the meaning on its own and
/// the pet and the panel cannot disagree.
enum PetStatus: String, CaseIterable, Codable {
    case idle, working, needsYou, done, failed, stopped

    var hex: UInt32 {
        switch self {
        case .idle:     return 0xCFE4F5
        case .working:  return 0xCFE4F5
        case .needsYou: return 0xFFB224
        case .done:     return 0x2FD6A8
        case .failed:   return 0xFF3B5C
        case .stopped:  return 0x8A8A8E
        }
    }
    var color: Color { Color(hex: hex) }

    var label: String {
        switch self {
        case .idle:     return "Ready"
        case .working:  return "Working"
        case .needsYou: return "Needs you"
        case .done:     return "Done"
        case .failed:   return "Failed"
        case .stopped:  return "Stopped"
        }
    }

    var symbol: String {
        switch self {
        case .idle:     return "circle"
        case .working:  return "circle.dotted"
        case .needsYou: return "hand.raised.fill"
        case .done:     return "checkmark"
        case .failed:   return "xmark"
        case .stopped:  return "stop.fill"
        }
    }

    /// Only rows every petdex sheet ships. Nothing here is synthesised.
    var sprite: PetState {
        switch self {
        case .idle:     return .idle
        case .working:  return .running
        case .needsYou: return .waiting
        case .done:     return .review
        case .failed:   return .failed
        case .stopped:  return .idle
        }
    }

    /// Higher wins when one pet has several sessions, or when choosing which
    /// pet the resting shelf should show.
    var urgency: Int {
        switch self {
        case .needsYou: return 5
        case .failed:   return 4
        case .working:  return 3
        case .done:     return 2
        case .stopped:  return 1
        case .idle:     return 0
        }
    }
}

// MARK: - Motion

/// Springs rather than durations. Each can be interrupted part-way and carries
/// its velocity into whatever comes next.
enum NotchMotion {
    /// Opening overshoots by a hair, so the shelf reads as one piece of
    /// material stretching.
    static var open: Animation { paced(.spring(response: 0.42, dampingFraction: 0.78)) }
    /// Closing never does: a shelf that bounces shut looks broken.
    static var close: Animation { paced(.spring(response: 0.34, dampingFraction: 1)) }
    /// Moving between modes, and between panel heights.
    static var morph: Animation { paced(.spring(response: 0.38, dampingFraction: 0.86)) }
    /// Content arriving inside the shelf.
    static func arrive(after delay: TimeInterval) -> Animation { paced(.smooth(duration: 0.3).delay(delay)) }
    /// Content leaving, always quicker than what replaces it.
    static func fade(_ seconds: TimeInterval, after delay: TimeInterval = 0) -> Animation {
        paced(.easeOut(duration: seconds).delay(delay))
    }
    /// With Reduce Motion on nothing travels or stretches; it only fades.
    static var reduced: Animation { fade(0.16) }

    /// How many times slower than life everything moves. Only the filmstrip
    /// changes it, to catch each step of a movement.
    static var slowdown = 1.0
    /// Set while filming, so that clocks on screen run as slowly as the rest.
    static var clockStart: Date?
    static func clock(_ date: Date) -> Date {
        clockStart.map { $0.addingTimeInterval(date.timeIntervalSince($0) / slowdown) } ?? date
    }
    private static func paced(_ animation: Animation) -> Animation {
        slowdown == 1 ? animation : animation.speed(1 / slowdown)
    }

    static func pick(_ animation: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? reduced : animation
    }
}

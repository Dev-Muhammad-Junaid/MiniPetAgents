import Foundation

/// Turns the bytes a program prints into text.
///
/// A read can end anywhere, including half way through a character. Those bytes
/// wait here for the rest. Decoding each read by itself fails on them, and the
/// whole read used to be thrown away.
final class TextStream {
    private var pending = Data()

    /// Nil when there is nothing complete to show yet.
    func add(_ data: Data) -> String? {
        pending.append(data)
        let unfinished = Self.unfinished(at: pending)
        let ready = pending.prefix(pending.count - unfinished)
        guard !ready.isEmpty else { return nil }
        let text = String(decoding: ready, as: UTF8.self)
        pending = Data(pending.suffix(unfinished))
        return text
    }

    /// How many bytes at the end belong to a character that is not all here.
    private static func unfinished(at data: Data) -> Int {
        for (back, byte) in data.suffix(3).reversed().enumerated() {
            if byte < 0x80 { return 0 }
            guard byte >= 0xC0 else { continue }
            let length = byte >= 0xF0 ? 4 : (byte >= 0xE0 ? 3 : 2)
            return length > back + 1 ? back + 1 : 0
        }
        return 0
    }
}

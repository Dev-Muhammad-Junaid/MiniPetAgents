import Foundation

/// What would change in a file, line by line.
struct FileChange: Equatable {
    struct Line: Equatable {
        enum Kind { case same, added, removed, gap }
        let kind: Kind
        let text: String
    }

    let path: String
    /// What the lines alone don't tell, such as that the file is new.
    let note: String?
    let lines: [Line]

    var added: Int { lines.filter { $0.kind == .added }.count }
    var removed: Int { lines.filter { $0.kind == .removed }.count }
    var isNew: Bool { note == Self.new }
    private static let new = "New file"

    /// Leave out `old` if there is no such file yet.
    init(path: String, old: String?, new: String, note: String? = nil) {
        self.path = path
        lines = Self.compare(Self.split(old ?? ""), Self.split(new))
        self.note = note ?? (old == nil ? Self.new : lines.isEmpty && old != new ? "Only its line breaks" : nil)
    }

    /// Claude says which text it wants to replace, or what the whole file should be.
    static func read(tool: String, input: [String: Any]) -> [FileChange] {
        guard let path = input["file_path"] as? String ?? input["notebook_path"] as? String else { return [] }
        if let edits = input["edits"] as? [[String: Any]] {
            return edits.flatMap { read(tool: tool, input: $0.merging(["file_path": path]) { $1 }) }
        }
        let everywhere = input["replace_all"] as? Bool == true ? "Everywhere in the file" : nil
        if let new = input["new_string"] as? String {
            let old = input["old_string"] as? String ?? ""
            return [FileChange(path: path, old: old.isEmpty ? nil : old, new: new, note: everywhere)]
        }
        if let cell = input["new_source"] as? String {
            let what = switch input["edit_mode"] as? String {
            case "insert"?: "Adds a cell"
            case "delete"?: "Deletes a cell"
            default:        "Replaces a cell"
            }
            return [FileChange(path: path, old: "", new: cell, note: what)]
        }
        guard let new = input["content"] as? String else { return [] }
        guard let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int else { return [FileChange(path: path, old: nil, new: new)] }
        let old = size < 1_000_000 ? try? String(contentsOfFile: path, encoding: .utf8) : nil
        return [FileChange(path: path, old: old ?? "", new: new, note: old == nil ? "Replaces the whole file" : nil)]
    }

    private static func split(_ text: String) -> [String] {
        var lines: [String] = []
        text.enumerateLines { line, _ in lines += line.pieces(of: 1_000) }
        return lines
    }

    private static func compare(_ old: [String], _ new: [String]) -> [Line] {
        // Most of a file stays as it is, so only the part between is compared.
        let most = min(old.count, new.count)
        var head = 0, tail = 0
        while head < most, old[head] == new[head] { head += 1 }
        while tail < most - head, old[old.count - 1 - tail] == new[new.count - 1 - tail] { tail += 1 }
        let a = Array(old[head..<old.count - tail]), b = Array(new[head..<new.count - tail])
        guard !a.isEmpty || !b.isEmpty else { return [] }

        // With much changed, finding what is left would help nobody and take long:
        // the time grows with the square of what is different.
        var gone = Set(a.indices), come = Set(b.indices)
        if a.count + b.count < 2_000 {
            (gone, come) = ([], [])
            for change in b.difference(from: a) {
                switch change {
                case .remove(let i, _, _): gone.insert(i)
                case .insert(let i, _, _): come.insert(i)
                }
            }
        }
        var all = old[max(0, head - 2)..<head].map { Line(kind: .same, text: $0) }, i = 0, j = 0
        while i < a.count || j < b.count {
            if gone.contains(i) { all.append(Line(kind: .removed, text: a[i])); i += 1 }
            else if come.contains(j) { all.append(Line(kind: .added, text: b[j])); j += 1 }
            else { all.append(Line(kind: .same, text: a[i])); i += 1; j += 1 }
        }
        all += old[(old.count - tail)...].prefix(2).map { Line(kind: .same, text: $0) }

        // Two lines around a change are enough to see where it is.
        let changed = all.indices.filter { all[$0].kind != .same }
        var near: Set<Int> = []
        for at in changed { near.formUnion(at - 2...at + 2) }
        return all.indices.reduce(into: []) { out, at in
            if near.contains(at) { out.append(all[at]) }
            else if let last = out.last, last.kind != .gap, at < changed.last ?? 0 { out.append(Line(kind: .gap, text: "")) }
        }
    }
}

extension String {
    /// In parts that can each be laid out in no time. A line of a megabyte, as
    /// in files made by a program, would keep the app busy for minutes.
    func pieces(of most: Int) -> [String] {
        guard utf8.count > most else { return [self] }
        var out: [String] = [], from = startIndex
        while from < endIndex {
            var to = utf8.index(from, offsetBy: most, limitedBy: endIndex) ?? endIndex
            if to < endIndex {
                // At the end of a line if there is one, and never inside a character.
                if let end = utf8[from..<to].lastIndex(of: 10) { to = utf8.index(after: end) }
                while to > from, to.samePosition(in: self) == nil { to = utf8.index(before: to) }
                if to == from { to = index(after: from) }
            }
            out.append(String(self[from..<to]))
            from = to
        }
        return out
    }

    /// Characters that can't be seen, or that turn the text around, could make a
    /// command look like another one. Here they are shown by their number.
    var revealed: String {
        String(unicodeScalars.reduce(into: String.UnicodeScalarView()) { out, c in
            switch c.value {
            case 0x09: out.append(contentsOf: "    ".unicodeScalars)
            case 0x00...0x08, 0x0B...0x1F, 0x7F...0x9F, 0xAD, 0x061C, 0x200B, 0x200E...0x200F, 0x202A...0x202E, 0x2060...0x206F, 0xFEFF, 0xE0000...0xE007F:
                out.append(contentsOf: "‹U+\(String(c.value, radix: 16, uppercase: true))›".unicodeScalars)
            default: out.append(c)
            }
        })
    }
}

import SwiftUI

/// An agent waiting for the user. All of what it asks for can be read, and
/// nothing is ever allowed by itself.
struct AskCard: View {
    let model: NotchModel
    let pet: NotchModel.Pet
    let ask: NotchModel.Ask
    @State private var answers: [String: Set<String>] = [:]
    @State private var step = 0
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: PetStatus.needsYou.symbol).font(.system(size: 13)).foregroundStyle(PetStatus.needsYou.color)
                    .accessibilityHidden(true)
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(NotchTheme.ink).lineLimit(2).layoutPriority(1)
                if let purpose = ask.request.purpose {
                    Text("“\(purpose.revealed)”").font(.system(size: 12)).foregroundStyle(NotchTheme.muted).lineLimit(1).help(purpose)
                }
                Spacer(minLength: 0)
            }
            switch ask.request.kind {
            case .tool:             tool
            case .plan(let plan):   planBody(plan)
            case .questions(let q): question(q)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(RoundedRectangle(cornerRadius: NotchTheme.cardRadius, style: .continuous)
            .strokeBorder(PetStatus.needsYou.color.opacity(contrast == .increased ? 1 : 0.35), lineWidth: 1))
    }

    private var title: String {
        switch ask.request.kind {
        case .plan:             return "\(pet.name) has a plan"
        case .questions(let q): return q[min(step, q.count - 1)].text
        case .tool:             return "\(pet.name) wants to \(ask.request.wish.revealed)"
        }
    }

    private var tool: some View {
        VStack(alignment: .leading, spacing: 12) {
            Group {
                if ask.request.changes.isEmpty { WordList(request: ask.request) }
                else { ChangeList(changes: ask.request.changes, folder: pet.folder) }
            }
            .frame(maxHeight: .infinity)
            .background(NotchTheme.ground)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(NotchTheme.hairline, lineWidth: 1))
            HStack(spacing: 8) {
                if let rule = ask.request.chatRule {
                    Text("In this chat: \(rule.revealed)").font(.system(size: 11)).foregroundStyle(NotchTheme.muted)
                        .lineLimit(1).truncationMode(.tail).help(rule).accessibilityHidden(true)
                }
                Spacer(minLength: 8)
                Button("Deny") { model.actions.decide(ask, .deny) }.buttonStyle(PillButtonStyle()).fixedSize()
                if let rule = ask.request.chatRule {
                    Button("Allow in this chat") { model.actions.decide(ask, .allowForChat) }.buttonStyle(PillButtonStyle())
                        .fixedSize().accessibilityHint("Stops asking about \(rule) until this chat ends")
                }
                Button("Allow once") { model.actions.decide(ask, .allow) }.buttonStyle(PillButtonStyle(kind: .primary)).fixedSize()
            }
        }
    }

    private func planBody(_ plan: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                Text(MarkdownText.inline(plan)).font(.system(size: 13)).foregroundStyle(NotchTheme.inkSoft)
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    .spoken(MarkdownText.plain(plan))
            }
            .scrollIndicatorsFlash(onAppear: true)
            HStack(spacing: 8) {
                Spacer()
                Button("Keep planning") { model.actions.decide(ask, .deny) }.buttonStyle(PillButtonStyle())
                Button("Go ahead") { model.actions.decide(ask, .allow) }.buttonStyle(PillButtonStyle(kind: .primary))
            }
        }
    }

    private func question(_ all: [PermissionRequest.Question]) -> some View {
        let q = all[min(step, all.count - 1)]
        let chosen = answers[q.text] ?? []
        return VStack(alignment: .leading, spacing: 6) {
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(q.options, id: \.label) { option in
                        Button { pick(option.label, in: q, of: all) } label: {
                            HStack(spacing: 10) {
                                Text(option.label).font(.system(size: 13, weight: .semibold)).foregroundStyle(NotchTheme.ink)
                                Text(option.detail).font(.system(size: 12)).foregroundStyle(NotchTheme.muted).lineLimit(1)
                                Spacer(minLength: 0)
                                if chosen.contains(option.label) {
                                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(NotchTheme.ink)
                                }
                            }
                            .padding(.horizontal, 12).frame(height: 32)
                        }
                        .buttonStyle(OptionStyle(isChosen: chosen.contains(option.label)))
                    }
                }
            }
            HStack(spacing: 8) {
                if all.count > 1 {
                    Text("\(min(step, all.count - 1) + 1) of \(all.count)").font(.system(size: 12)).foregroundStyle(NotchTheme.muted)
                }
                Spacer()
                Button("Skip") { model.actions.decide(ask, .deny) }.buttonStyle(PillButtonStyle())
                if q.allowsSeveral {
                    Button("Next") { next(all) }.buttonStyle(PillButtonStyle(kind: .primary)).disabled(chosen.isEmpty)
                }
            }
        }
    }

    private func pick(_ label: String, in q: PermissionRequest.Question, of all: [PermissionRequest.Question]) {
        if q.allowsSeveral {
            answers[q.text, default: []].formSymmetricDifference([label])
        } else {
            answers[q.text] = [label]
            next(all)
        }
    }

    private func next(_ all: [PermissionRequest.Question]) {
        guard step + 1 >= all.count else { step += 1; return }
        model.actions.decide(ask, .answer(answers.mapValues { $0.sorted().joined(separator: ", ") }))
    }

    // MARK: Height

    /// What a question would like to have. The card scrolls if it gets less.
    static func height(of request: PermissionRequest) -> CGFloat {
        switch request.kind {
        case .plan:             return 250
        case .questions(let q): return 98 + CGFloat(min(4, q.first?.options.count ?? 2)) * 38
        case .tool:
            let most: CGFloat = 190
            let wanted = request.changes.isEmpty ? WordList.height(of: request, most: most) : ChangeList.height(of: request.changes, most: most)
            return 108 + min(max(wanted, 50), most)
        }
    }

    /// How many rows a text takes. Stops counting where it will scroll anyway,
    /// since this is asked often and the text may be very long.
    fileprivate static func rows(_ text: String, width: Int) -> CGFloat {
        var rows = 1, column = 0
        for c in text where rows < 12 {
            column += 1
            if c.isNewline { (rows, column) = (rows + 1, 0) }
            else if column > width { (rows, column) = (rows + 1, 1) }
        }
        return CGFloat(rows)
    }
}

private struct OptionStyle: ButtonStyle {
    let isChosen: Bool
    @State private var isHovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isChosen || isHovering ? NotchTheme.pill : NotchTheme.cardRaised))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isChosen ? NotchTheme.muted : NotchTheme.hairline, lineWidth: 1))
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.8 : 1)
            .onHover { isHovering = $0 }
    }
}

// MARK: - What it asks for

/// The command or the place, and everything else that was said about it.
private struct WordList: View {
    let request: PermissionRequest

    static func height(of request: PermissionRequest, most: CGFloat) -> CGFloat {
        var sum: CGFloat = 20 + (request.detail.isEmpty ? 0 : 15 * AskCard.rows(request.detail, width: 89))
        for (i, other) in request.others.enumerated() where sum < most {
            sum += (i == 0 && request.detail.isEmpty ? 0 : 6) + 14 * AskCard.rows(other.name + "  " + other.value, width: 97)
        }
        return sum
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                if !request.detail.isEmpty {
                    LongText(text: request.detail).font(.system(size: 12.5, design: .monospaced)).foregroundStyle(NotchTheme.ink)
                }
                ForEach(request.others, id: \.name) { other in
                    LongText(name: other.name, text: other.value).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(NotchTheme.inkSoft)
                }
                if request.detail.isEmpty, request.others.isEmpty {
                    Text(request.tool.revealed).font(.system(size: 12.5, design: .monospaced)).foregroundStyle(NotchTheme.inkSoft)
                }
            }
            .padding(10)
        }
        .scrollIndicatorsFlash(onAppear: true)
    }

    /// Laid out piece by piece, so that even a megabyte opens at once.
    private struct LongText: View {
        var name: String?
        let text: String

        var body: some View {
            let pieces = text.pieces(of: 2_000)
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(pieces.indices, id: \.self) { i in
                    (((i == 0 ? name.map { Text($0 + "  ").foregroundColor(NotchTheme.muted) } : nil) ?? Text(""))
                        + Text(pieces[i].revealed))
                        .spoken((i == 0 ? name.map { $0 + ": " } ?? "" : "") + pieces[i].revealed)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
        }
    }
}

/// The files, and what would change in them.
private struct ChangeList: View {
    let changes: [FileChange]
    /// Where the pet works, as it is shown: "~/Projects/web".
    let folder: String

    private static let rowHeight: CGFloat = 17

    static func height(of changes: [FileChange], most: CGFloat) -> CGFloat {
        var sum: CGFloat = 0
        for change in changes where sum < most {
            sum += 37
            for line in change.lines {
                sum += rowHeight * AskCard.rows(line.text, width: 94)
                if sum >= most { break }
            }
        }
        return sum
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(changes.indices, id: \.self) { i in
                    title(changes[i])
                    Rectangle().fill(NotchTheme.hairline).frame(height: 1).padding(.bottom, 4)
                    ForEach(changes[i].lines.indices, id: \.self) { row(changes[i].lines[$0]) }
                    Color.clear.frame(height: 4)
                }
            }
        }
        .scrollIndicatorsFlash(onAppear: true)
        .textSelection(.enabled)
    }

    private func title(_ change: FileChange) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(place(change.path).revealed).foregroundStyle(NotchTheme.ink).fixedSize(horizontal: false, vertical: true)
            if let note = change.note { Text(note).font(.system(size: 11)).foregroundStyle(NotchTheme.muted).fixedSize() }
            Spacer(minLength: 8)
            if change.added > 0 { Text("+\(change.added)").foregroundStyle(PetStatus.done.color).fixedSize() }
            if change.removed > 0 { Text("−\(change.removed)").foregroundStyle(PetStatus.failed.color).fixedSize() }
        }
        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
        .padding(.horizontal, 12).frame(minHeight: 28)
        .spoken("\(place(change.path).revealed), \(change.note.map { "\($0), " } ?? "")\(change.added) lines added, \(change.removed) removed")
    }

    private func row(_ line: FileChange.Line) -> some View {
        let (mark, tint, said): (String, Color?, String) = switch line.kind {
        case .added:   ("+", PetStatus.done.color, "Added: ")
        case .removed: ("−", PetStatus.failed.color, "Removed: ")
        case .same:    (" ", nil, "")
        case .gap:     ("⋯", nil, "")
        }
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(mark).foregroundStyle(tint ?? NotchTheme.muted).frame(width: 9)
            Text(line.text.revealed).foregroundStyle(tint == nil ? NotchTheme.muted : NotchTheme.ink)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 11.5, design: .monospaced))
        .padding(.horizontal, 12).frame(minHeight: Self.rowHeight)
        .background(tint?.opacity(0.13))
        .spoken(line.kind == .gap ? "Lines left out" : said + line.text.revealed)
    }

    /// Short if it is where the pet works, and in full if it isn't.
    private func place(_ path: String) -> String {
        let home = NSHomeDirectory(), short = path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
        return short.hasPrefix(folder + "/") ? String(short.dropFirst(folder.count + 1)) : short
    }
}

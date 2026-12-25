import SwiftUI

enum MarkdownText {
    /// Bold, italics, code and links, with line breaks kept. Text that does
    /// not parse is shown exactly as it came.
    static func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }

    /// The words alone, for VoiceOver.
    static func plain(_ text: String) -> String { String(inline(text).characters) }
}

// MARK: - Chat

/// The conversation with the pet at the front. Choosing another pet changes
/// the conversation.
struct ChatView: View {
    let model: NotchModel
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(spacing: 0) {
            if let pet = model.front, let speaker = model.speaker {
                header(pet)
                Rectangle().fill(NotchTheme.hairline).frame(height: 1).padding(.horizontal, 16)
                Group {
                    if let elsewhere = speaker.elsewhere { visiting(speaker, elsewhere) }
                    else if model.talk.lines.isEmpty { greeting(speaker) } else { transcript(speaker) }
                }
                .followsRow(of: model, as: speaker)
                if let ask = model.ask(of: speaker) {
                    AskCard(model: model, pet: speaker, ask: ask).id(ask.id)
                        .frame(height: min(AskCard.height(of: ask.request), 236)).padding(.horizontal, 12).padding(.bottom, 12)
                } else if speaker.elsewhere == nil {
                    composer(speaker)
                }
            }
        }
        .frame(height: 360)
        .notchCard()
        .clipShape(RoundedRectangle(cornerRadius: NotchTheme.cardRadius, style: .continuous))
        .onAppear { isTyping = true }
        .onChange(of: model.talk.pet) { if !isTyping { isTyping = true } }
    }

    private func header(_ pet: NotchModel.Pet) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 12) {
                SpriteView(slug: pet.sprite, state: pet.status.sprite).frame(width: 32, height: 32)
                    .opacity(model.flight == nil ? 1 : 0)
                    .overlay(alignment: .bottomTrailing) {
                        Sigil(provider: pet.provider, tint: pet.status.color, size: 15).offset(x: 4, y: 3)
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(pet.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(NotchTheme.ink)
                    Text(pet.status == .working ? pet.caption : "\(pet.provider.displayName) · \(pet.folder)")
                        .font(.system(size: 11)).foregroundStyle(NotchTheme.muted).lineLimit(1).truncationMode(.middle)
                }
            }
            .spoken("\(pet.name), \(pet.provider.displayName), \(pet.status == .working ? "Working, " + pet.caption : pet.status.label + ", " + pet.folder)")
            .accessibilityAddTraits(.isHeader)
            .followsRow(of: model, as: pet)
            Spacer()
            if model.pets.count > 1 {
                IconButton(symbol: "chevron.left", label: "Previous pet", size: 28) { model.step(-1) }
                IconButton(symbol: "chevron.right", label: "Next pet", size: 28) { model.step(1) }
            }
            if pet.elsewhere == nil {
                IconButton(symbol: "square.and.pencil", label: "New chat", size: 28) { model.actions.newChat(pet.id) }
            }
        }
        .padding(.horizontal, 16).frame(height: 54)
    }

    /// A session started somewhere else. Its conversation stays there.
    private func visiting(_ pet: NotchModel.Pet, _ elsewhere: NotchModel.Elsewhere) -> some View {
        VStack(spacing: 14) {
            SpriteView(slug: pet.sprite, state: pet.status.sprite).frame(width: 72, height: 72)
            Text(pet.caption).font(.system(size: 13)).foregroundStyle(NotchTheme.inkSoft).lineLimit(3).multilineTextAlignment(.center)
            if let app = elsewhere.app {
                Button("Go to \(app)") { model.actions.goTo(pet.id) }.buttonStyle(PillButtonStyle(kind: .primary))
            }
        }
        .padding(.horizontal, 60).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Nothing said yet: the pet waves, and offers a few ways to begin.
    private func greeting(_ pet: NotchModel.Pet) -> some View {
        let isHome = pet.folder == "~"
        return VStack(spacing: 14) {
            SpriteView(slug: pet.sprite, state: .waving).frame(width: 72, height: 72)
            Text(isHome ? "\(pet.name) is in your home folder. Give it a project to work in."
                        : "\(pet.name) is ready in \(pet.folder)")
                .font(.system(size: 13)).foregroundStyle(NotchTheme.muted)
            HStack(spacing: 8) {
                if isHome { Button("Choose a folder…") { model.actions.petSettings(pet.id) }.buttonStyle(PillButtonStyle()) }
                ForEach(isHome ? ["What can you do?"] : ["Explain this project", "What changed lately?", "Run the tests"], id: \.self) { text in
                    Button(text) { model.actions.send(pet.id, text) }.buttonStyle(PillButtonStyle())
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func transcript(_ pet: NotchModel.Pet) -> some View {
        ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(model.talk.lines) { ChatLineView(line: $0, pet: pet.name) }
                    if pet.status == .working, model.talk.lines.last?.kind != .reply {
                        HStack(spacing: 7) {
                            PulseDot(tint: NSColor(hex: pet.status.hex), isPulsing: true).frame(width: 7, height: 7)
                            Text("\(pet.word)…").font(.system(size: 12, weight: .medium)).foregroundStyle(NotchTheme.muted)
                            Spacer()
                        }
                        .padding(.horizontal, 4)
                    }
                    // The space below the last line belongs to the end, or it
                    // would be left out when scrolling there.
                    Color.clear.frame(height: 13).id("end")
                }
                .padding(.horizontal, 16).padding(.top, 12)
            }
            // Every conversation is read from its own end.
            .id(pet.id)
            .defaultScrollAnchor(.bottom)
            .onChange(of: model.talk) { scroller.scrollTo("end", anchor: .bottom) }
        }
        .frame(maxHeight: .infinity)
    }

    private func composer(_ pet: NotchModel.Pet) -> some View {
        @Bindable var model = model
        let isBusy = pet.status == .working
        return HStack(alignment: .bottom, spacing: 8) {
            TextField("Ask \(pet.name)", text: $model.draft,
                      prompt: Text("Ask \(pet.name)…").foregroundStyle(NotchTheme.muted), axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(NotchTheme.ink)
                .lineLimit(1...4).focused($isTyping).accessibilityLabel("Message to \(pet.name)")
                .onSubmit { model.sendDraft(); isTyping = true }
                .padding(.vertical, 9)
            Button {
                if isBusy { model.actions.stop(pet.id) } else { model.sendDraft() }
            } label: {
                Image(systemName: isBusy ? "stop.fill" : "arrow.up")
                    .font(.system(size: 12, weight: .bold)).foregroundStyle(.black)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(canPress(isBusy) ? Color.white : NotchTheme.muted.opacity(0.5)))
                    .contentShape(Circle().inset(by: -4))
            }
            .buttonStyle(.plain).disabled(!canPress(isBusy)).padding(.bottom, 4)
            .help(isBusy ? "Stop" : "Send").accessibilityLabel(isBusy ? "Stop" : "Send")
        }
        .padding(.leading, 14).padding(.trailing, 5)
        .background(RoundedRectangle(cornerRadius: 17, style: .continuous).fill(Color(hex: 0x212124)))
        .edged(RoundedRectangle(cornerRadius: 17, style: .circular))
        .padding(.horizontal, 16).padding(.bottom, 14).padding(.top, 4)
    }

    private func canPress(_ isBusy: Bool) -> Bool {
        isBusy || !model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct ChatLineView: View {
    let line: NotchModel.Line
    /// Whose chat it is. Who said what shows only in its place and shade.
    let pet: String
    @Environment(\.openURL) private var openURL

    var body: some View {
        switch line.kind {
        case .user:
            HStack { Spacer(minLength: 90); bubble(Color(hex: 0x303035), NotchTheme.ink) }
        case .reply:
            HStack { bubble(NotchTheme.cardRaised, Color(hex: 0xDADAE0)); Spacer(minLength: 60) }
        case .tool:
            HStack(spacing: 6) {
                Image(systemName: "wrench.and.screwdriver").font(.system(size: 9))
                Text(line.text).font(.system(size: 11, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .foregroundStyle(NotchTheme.muted).padding(.horizontal, 4).spoken(line.text)
        case .error:
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).padding(.top, 2)
                Text(line.text).font(.system(size: 12.5)).textSelection(.enabled)
                Spacer(minLength: 0)
            }
            .foregroundStyle(PetStatus.failed.color).padding(.horizontal, 4).spoken("Problem: \(line.text)")
        case .note:
            Text(line.text).font(.system(size: 11)).foregroundStyle(NotchTheme.muted)
        }
    }

    private func bubble(_ fill: Color, _ ink: Color) -> some View {
        let text = MarkdownText.inline(line.text)
        let links = text.runs.compactMap(\.link)
        return Text(text).font(.system(size: 13)).lineSpacing(2).foregroundStyle(ink)
            .textSelection(.enabled)
            .padding(.horizontal, 13).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(fill))
            .edged(RoundedRectangle(cornerRadius: 15, style: .circular))
            .spoken("\(line.kind == .user ? "You" : pet): \(String(text.characters))")
            .accessibilityActions { ForEach(links, id: \.self) { link in Button("Open \(link.host() ?? link.lastPathComponent)") { openURL(link) } } }
    }
}

// MARK: - Activity

/// Every pet's turns in one list. Live ones are on top and move; finished ones
/// settle below and hold still.
struct ActivityView: View {
    let model: NotchModel

    var body: some View {
        let live = model.rows.filter { $0.endedAt == nil }
        let rest = model.rows.filter { $0.endedAt != nil }
        Group {
            if model.rows.isEmpty {
                VStack(spacing: 6) {
                    Text("Nothing has happened yet").font(.system(size: 15, weight: .semibold)).foregroundStyle(NotchTheme.ink)
                    Text("Every pet's work shows up here, with what it took.")
                        .font(.system(size: 13)).foregroundStyle(NotchTheme.muted)
                }
                .frame(maxWidth: .infinity).frame(height: 150)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if !live.isEmpty { heading("Working now"); ForEach(live) { row($0) } }
                        if !rest.isEmpty { heading(live.isEmpty ? "Recent" : "Earlier"); ForEach(rest) { row($0) } }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                }
                .frame(height: model.expandedHeight - NotchModel.chromeHeight - 14)
            }
        }
        .notchCard()
        .animation(NotchMotion.morph, value: model.rows.map(\.id))
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(NotchTheme.muted)
            .padding(.horizontal, 10).frame(height: 24).accessibilityAddTraits(.isHeader)
    }

    private func row(_ row: NotchModel.Row) -> some View {
        ActivityRowView(row: row) {
            model.select(id: row.pet)
            if row.status == .needsYou || row.look != nil { model.show(.pets); model.openPet(true) } else { model.show(.chat) }
        } fix: {
            if let remedy = row.remedy { model.actions.fix(remedy) }
        }
    }
}

struct ActivityRowView: View {
    let row: NotchModel.Row
    let open: () -> Void
    let fix: () -> Void
    @State private var isHovering = false

    private var said: String {
        let time = row.startedAt.map { TurnMeta.said((row.endedAt ?? NotchMotion.clock(.now)).timeIntervalSince($0), row.usage) }
        return ["\(row.petName), \(row.provider.displayName)", row.status.label, row.text, time ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    var body: some View {
        HStack(spacing: 13) {
            ZStack {
                if row.endedAt == nil {
                    StatusRing(tint: NSColor(hex: row.status.hex), isTurning: row.status == .working)
                }
                SpriteView(slug: row.look ?? row.pet, state: row.endedAt == nil ? row.status.sprite : .idle, isPlaying: row.endedAt == nil)
                    .frame(width: 26, height: 26).opacity(row.endedAt == nil ? 1 : 0.75)
            }
            .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(row.petName) · \(row.provider.displayName)").font(.system(size: 12)).foregroundStyle(NotchTheme.muted)
                Group {
                    if row.endedAt == nil {
                        Text("\(row.word)…").fontWeight(.semibold).foregroundStyle(NotchTheme.ink)
                            + Text("  \(row.text)").foregroundStyle(NotchTheme.muted)
                    } else {
                        Text(row.text).foregroundStyle(NotchTheme.inkSoft)
                    }
                }
                .font(.system(size: 14)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if row.status != .working { StatusChip(status: row.status) }
            if let remedy = row.remedy {
                Button(remedy.title, action: fix).buttonStyle(PillButtonStyle())
            }
            TurnMeta(startedAt: row.startedAt, endedAt: row.endedAt, usage: row.usage)
                .font(.system(size: 12)).monospacedDigit().foregroundStyle(NotchTheme.muted)
                .lineLimit(1).frame(width: 134, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .frame(height: NotchModel.rowHeight)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(isHovering ? 0.05 : 0)))
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .onTapGesture(perform: open)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(said)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, open)
        .accessibilityActions { if let remedy = row.remedy { Button(remedy.title, action: fix) } }
    }
}

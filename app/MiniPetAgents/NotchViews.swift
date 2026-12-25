import SwiftUI

/// The whole shelf: one black shape that changes size, with content inside it.
///
/// Everything here keeps a fixed place in a window of fixed size. Only the
/// outline, opacity and transforms animate, none of which need a layout pass.
struct NotchRootView: View {
    let model: NotchModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            outline(isTrim: false).fill(NotchTheme.ground)
            ZStack(alignment: .top) {
                switch model.stage {
                case .hidden:
                    Color.clear
                case .resting:
                    RestingView(model: model)
                        .frame(width: model.geometry.restingSize.width, height: model.geometry.restingSize.height)
                        .transition(arrival)
                case .expanded:
                    ExpandedView(model: model)
                        .frame(width: model.geometry.expandedSize(height: 0).width)
                        .transition(arrival)
                }
                if let flight = model.flight, let perch = model.perch {
                    SpriteView(slug: flight.pet, state: flight.state)
                        .frame(width: NotchTheme.heroSize, height: NotchTheme.heroSize)
                        .scaleEffect(perch.size / NotchTheme.heroSize)
                        .offset(x: perch.x, y: perch.y - NotchTheme.heroSize / 2)
                        .allowsHitTesting(false)
                        .transition(.identity)
                }
            }
            .padding(.top, model.geometry.topInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipShape(outline(isTrim: true))
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }

    private var radius: CGFloat {
        switch model.stage {
        case .hidden:   return 10
        case .resting:  return 16
        case .expanded: return NotchTheme.panelRadius
        }
    }

    private func outline(isTrim: Bool) -> NotchShape {
        // Below a Dynamic Island the shelf stands alone, so it has no ears.
        NotchShape(size: model.shelfSize, ear: model.stage == .hidden ? 5 : (model.stage == .resting ? 8 : 14),
                   radius: radius, topInset: model.geometry.topInset,
                   isFree: !model.geometry.isFlush, isTrim: isTrim)
    }

    private var arrival: AnyTransition {
        reduceMotion ? .opacity
            : .asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.96, anchor: .top)).animation(NotchMotion.arrive(after: 0.04)),
                          removal: .opacity.animation(NotchMotion.fade(0.12)))
    }
}

// MARK: - Resting

/// One pet on the left, everyone else on the right, and the camera housing in
/// the gap between them. Content sits at the two ends of our own shelf.
struct RestingView: View {
    let model: NotchModel
    static let leading: CGFloat = 13
    static let petSize: CGFloat = 28

    var body: some View {
        let width = model.geometry.restingSize.width
        let side = model.geometry.sideWidth(in: width) ?? width / 2
        HStack(spacing: 0) {
            HStack(spacing: 8) {
                if let pet = model.spokesPet {
                    SpriteView(slug: pet.sprite, state: pet.status.sprite)
                        .frame(width: Self.petSize, height: Self.petSize)
                        .opacity(model.flight == nil ? 1 : 0)
                    if pet.status != .idle {
                        Text(pet.status == .working ? pet.shortWord : pet.status.label)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(pet.status == .working ? NotchTheme.ink : pet.status.color)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .contentTransition(.opacity)
                    }
                }
            }
            .padding(.leading, Self.leading)
            .frame(width: side, alignment: .leading)

            Spacer(minLength: 0)

            Group {
                if model.pets.isEmpty {
                    Text("Add a pet").font(.system(size: 12, weight: .medium)).foregroundStyle(NotchTheme.muted)
                } else {
                    RosterCluster(pets: model.pets.filter { $0.id != model.spokesPet?.id })
                }
            }
            .padding(.trailing, 15)
            .frame(width: side, alignment: .trailing)
        }
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { model.actions.expand() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary)
        .accessibilityHint("Opens your pets")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.actions.expand() }
    }

    private var summary: String {
        guard let pet = model.spokesPet else { return "No pets yet" }
        let others = model.pets.count - 1
        return "\(pet.name), \(pet.status.label)" + (others > 0 ? ", and \(others) more" : "")
    }
}

/// The other pets as a two-by-two cluster of small lights. A light that
/// pulses is a pet at work; its colour says how it is getting on.
struct RosterCluster: View {
    let pets: [NotchModel.Pet]

    var body: some View {
        let shown = Array(pets.sorted { $0.status.urgency > $1.status.urgency }.prefix(4))
        let columns = shown.count > 1 ? 2 : 1
        VStack(alignment: .trailing, spacing: 4) {
            ForEach(0..<max(1, (shown.count + columns - 1) / columns), id: \.self) { r in
                HStack(spacing: 4) {
                    ForEach(shown.dropFirst(r * columns).prefix(columns)) { pet in
                        PulseDot(tint: NSColor(hex: pet.status.hex), isPulsing: pet.status == .working)
                            .frame(width: 12, height: 12)
                    }
                }
            }
        }
    }
}

// MARK: - Expanded

struct ExpandedView: View {
    let model: NotchModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            chrome
            ZStack(alignment: .top) {
                if model.pets.isEmpty {
                    EmptyRoster(model: model)
                } else {
                    // One surface that every mode is drawn on. It changes height
                    // and stays, so only what is on it comes and goes.
                    Color.clear.frame(maxWidth: .infinity).frame(height: model.surfaceHeight).notchCard()
                    Group {
                        switch model.mode {
                        case .pets:     PetsView(model: model).transition(swap)
                        case .chat:     ChatView(model: model).transition(swap)
                        case .activity: ActivityView(model: model).transition(swap)
                        }
                    }
                    .zIndex(Double(model.modeChanges))
                }
            }
            .padding(.horizontal, 14)
            Spacer(minLength: 0)
        }
    }

    private var swap: AnyTransition {
        reduceMotion ? .opacity : .asymmetric(
            insertion: .opacity.combined(with: .offset(y: 6)).animation(NotchMotion.arrive(after: 0.06)),
            removal: .opacity.animation(NotchMotion.fade(0.11)))
    }

    /// Sits in the menu bar band, on either side of the camera housing.
    private var chrome: some View {
        HStack(spacing: 8) {
            if !model.pets.isEmpty { ModeRail(model: model) }
            Spacer(minLength: model.geometry.obstacle?.width ?? 12)
            Text(meta).font(.system(size: 12)).foregroundStyle(NotchTheme.muted).lineLimit(1)
                .padding(.trailing, 4)
            IconButton(symbol: "plus", label: "Add a pet") { model.actions.addPet() }
            IconButton(symbol: "gearshape", label: "Settings") { model.actions.settings() }
            IconButton(symbol: "power", label: "Quit Mini Pet Agents") { model.actions.quit() }
        }
        .padding(.horizontal, 14)
        .padding(.top, 9)
        .frame(height: NotchModel.chromeHeight, alignment: .top)
    }

    private var meta: String {
        if model.isDemo { return "Demo data" }
        if model.mode == .activity, model.totals.turns > 0 {
            var parts = ["\(model.totals.turns) turn\(model.totals.turns == 1 ? "" : "s")"]
            if model.totals.tokens > 0 { parts.append(TurnUsage.compact(model.totals.tokens)) }
            if let c = model.totals.costUSD, c > 0 { parts.append(TurnUsage.money(c)) }
            return parts.joined(separator: " · ")
        }
        if let used = model.plan?.fiveHour?.used { return "Claude plan \(Int((used * 100).rounded()))% used" }
        return model.pets.isEmpty ? "" : "\(model.pets.count) pet\(model.pets.count == 1 ? "" : "s")"
    }
}

/// The active fill slides between segments, so the choice reads as one object
/// moving rather than one switching off and another on.
struct ModeRail: View {
    let model: NotchModel
    @Namespace private var rail

    var body: some View {
        HStack(spacing: 2) {
            ForEach(NotchModel.Mode.allCases) { mode in
                let isOn = mode == model.mode
                Button { model.show(mode) } label: {
                    HStack(spacing: 6) {
                        Group {
                            if mode == .pets { PetMark(size: 14) }
                            else { Image(systemName: mode.symbol).font(.system(size: 12, weight: .medium)) }
                        }
                        .frame(width: 15)
                        // Bold text is wider. Reserving that width keeps the
                        // rail still when the choice changes.
                        ZStack {
                            Text(mode.title).font(.system(size: 13, weight: .semibold)).opacity(isOn ? 1 : 0)
                            Text(mode.title).font(.system(size: 13, weight: .medium)).opacity(isOn ? 0 : 1)
                        }
                    }
                    .foregroundStyle(isOn ? NotchTheme.ink : NotchTheme.muted)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background {
                        if isOn { Capsule(style: .circular).fill(NotchTheme.pill).matchedGeometryEffect(id: "pill", in: rail) }
                    }
                    .overlay(alignment: .topTrailing) {
                        if mode == .pets, !isOn, !model.asks.isEmpty {
                            Circle().fill(PetStatus.needsYou.color).frame(width: 7, height: 7).offset(x: -7, y: 5)
                        }
                    }
                    .contentShape(Capsule(style: .circular))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(mode.title)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule(style: .circular).fill(NotchTheme.track))
        .fixedSize()
    }
}

struct EmptyRoster: View {
    let model: NotchModel

    var body: some View {
        let areAway = model.awayCount > 0
        VStack(spacing: 6) {
            Text(areAway ? "Everyone is out on the desktop" : "No pets yet")
                .font(.system(size: 19, weight: .semibold)).foregroundStyle(NotchTheme.ink)
            Text(areAway ? "A pet is either here or out there, never both."
                         : "Each pet is one of your coding agents. Add one to begin.")
                .font(.system(size: 13)).foregroundStyle(NotchTheme.muted)
            HStack(spacing: 8) {
                if areAway { Button("Call them in") { model.actions.callHome() }.buttonStyle(PillButtonStyle(kind: .primary)) }
                else { Button("Meet the originals") { model.actions.addStarters() }.buttonStyle(PillButtonStyle(kind: .primary)) }
                Button(areAway ? "Add a pet" : "Browse more pets") { model.actions.addPet() }.buttonStyle(PillButtonStyle())
            }
            .padding(.top, 10)
        }
        .frame(maxWidth: .infinity).frame(height: 168)
        .notchCard()
    }
}

// MARK: - Pets

struct PetsView: View {
    let model: NotchModel

    var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 0) {
                CarouselView(model: model).frame(height: 116)
                if let pet = model.front {
                    VStack(spacing: 5) {
                        Text(pet.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(NotchTheme.ink)
                        Text("\(pet.provider.displayName) · \(pet.folder)")
                            .font(.system(size: 11)).foregroundStyle(NotchTheme.muted)
                            .lineLimit(1).truncationMode(.middle).frame(maxWidth: 320)
                        Capsule(style: .circular).fill(pet.status.color).frame(width: NotchTheme.heroRing, height: 3).padding(.top, 3)
                    }
                    .followsRow(of: model, as: pet)
                    .accessibilityHidden(true)
                }
            }
            .padding(.top, 14)
            .frame(maxWidth: .infinity).frame(height: NotchModel.rosterHeight, alignment: .top)
            .notchCard()
            // The light belongs to the stage the pet stands on.
            .clipShape(RoundedRectangle(cornerRadius: NotchTheme.cardRadius, style: .continuous))

            if model.isPetOpen, let pet = model.speaker {
                Group {
                    if let ask = model.ask(of: pet) {
                        AskCard(model: model, pet: pet, ask: ask).id(ask.id)
                    } else {
                        PetDetail(model: model, pet: pet)
                    }
                }
                .followsRow(of: model, as: pet)
                .frame(height: model.detailHeight)
                .notchCard()
                .clipShape(RoundedRectangle(cornerRadius: NotchTheme.cardRadius, style: .continuous))
                .transition(.opacity.combined(with: .offset(y: -10)))
            } else if let greeting = model.greeting {
                GreetingCard(model: model, greeting: greeting)
                    .frame(height: model.detailHeight)
                    .notchCard()
                    .transition(.opacity.combined(with: .offset(y: -10)))
            }
        }
    }
}

/// The character select. Everything is placed from one continuous position,
/// so pets travel with your fingers.
struct CarouselView: View {
    let model: NotchModel
    static let centreY: CGFloat = 52

    var body: some View {
        GeometryReader { box in
            let position = model.carousel.position
            let centre = Int(position.rounded())
            let mid = CGPoint(x: box.size.width / 2, y: Self.centreY)
            // Half way round a ring is where a pet would meet itself, so each
            // one has faded out by the time it gets there.
            let reach = model.carousel.isRing ? min(3.4, Double(model.pets.count) / 2) : 3.4
            // Whoever comes in next is there before he can be seen, and not just
            // when the front pet changes, which is work enough for one picture.
            let edge = reach + (position == position.rounded() ? 0 : 0.3)
            ZStack {
                hero(at: mid, offset: position - Double(centre))
                ForEach(slots(around: centre), id: \.self) { slot in
                    let d = Double(slot) - position
                    let index = model.carousel.index(for: slot)
                    if model.pets.indices.contains(index), abs(d) < edge {
                        figure(model.pets[index], index: index, isFront: slot == centre)
                            .scaleEffect(Self.size(d) / NotchTheme.heroSize)
                            .opacity(model.flight?.pet == model.pets[index].id ? 0
                                     : Self.opacity(d) * min(1, max(0, (reach - abs(d)) * 2)))
                            .position(x: mid.x + Self.travel(d), y: mid.y)
                            .zIndex(10 - abs(d))
                    }
                }
            }
        }
    }

    private func slots(around centre: Int) -> [Int] {
        let all = (centre - 4)...(centre + 4)
        return model.carousel.isRing ? Array(all) : all.filter { model.pets.indices.contains($0) }
    }

    private func figure(_ pet: NotchModel.Pet, index: Int, isFront: Bool) -> some View {
        Button {
            if isFront { model.openPet(!model.isPetOpen) } else { model.select(index) }
        } label: {
            SpriteView(slug: pet.sprite, state: pet.status.sprite)
                .frame(width: NotchTheme.heroSize, height: NotchTheme.heroSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(pet.name), \(pet.provider.displayName), \(pet.status.label)")
        .accessibilityHint(isFront ? "Shows what it is doing" : "Brings it to the front")
        .accessibilityAddTraits(isFront ? .isSelected : [])
    }

    /// Ring, light and provider mark belong to the front position, not to any
    /// pet, so they fade as the row moves and return when it lands.
    @ViewBuilder
    private func hero(at mid: CGPoint, offset: Double) -> some View {
        if let pet = model.front {
            let presence = max(0, 1 - abs(offset) * 2.4)
            RadialGradient(colors: [pet.status.color.opacity(0.26), pet.status.color.opacity(0)],
                           center: .center, startRadius: 8, endRadius: 82)
                .frame(width: 168, height: 168).position(mid).opacity(presence)
                .allowsHitTesting(false).zIndex(0)
            StatusRing(tint: NSColor(hex: pet.status.hex), isTurning: pet.status == .working)
                .frame(width: NotchTheme.heroRing, height: NotchTheme.heroRing)
                .position(mid).opacity(presence).zIndex(1)
            Sigil(provider: pet.provider, tint: pet.status.color)
                .position(x: mid.x + 38, y: mid.y + 36).opacity(presence).zIndex(20)
                .allowsHitTesting(false)
        }
    }

    // The design's sizes and gaps, joined up so they hold between slots too.
    static func size(_ d: Double) -> CGFloat { blend(abs(d), [84, 54, 40, 30, 24]) }
    static func opacity(_ d: Double) -> Double { Double(blend(abs(d), [1, 0.55, 0.38, 0.16, 0])) }
    static func travel(_ d: Double) -> CGFloat { blend(abs(d), [0, 109, 196, 268, 330]) * (d < 0 ? -1 : 1) }

    private static func blend(_ d: Double, _ stops: [CGFloat]) -> CGFloat {
        let i = min(Int(d), stops.count - 2)
        let t = CGFloat(min(d - Double(i), 1))
        return stops[i] + (stops[i + 1] - stops[i]) * t
    }
}

extension View {
    /// For whatever belongs to the pet in front: its name, its card, its chat.
    /// It travels with the row and has faded out by the time the next pet is
    /// nearer, so the words of two pets are never on top of each other.
    func followsRow(of model: NotchModel, as pet: NotchModel.Pet) -> some View { modifier(FollowsRow(model: model, pet: pet.id)) }
}

private struct FollowsRow: ViewModifier {
    let model: NotchModel, pet: String
    private struct Place: Equatable { let position: Double, pet: String, isFront: Bool }

    /// The next pet's words take the place of the last one's while neither can be
    /// seen. Building the whole card again for that would hold up the row at the
    /// very moment it is fastest.
    func body(content: Content) -> some View {
        let position = model.carousel.position, away = position.rounded() - position, isFront = model.front?.id == pet
        content
            .offset(x: CarouselView.travel(away))
            .opacity(isFront ? max(0, 1 - abs(away) * 2.2) : 0)
            .transaction(value: Place(position: position, pet: pet, isFront: isFront)) { $0.animation = nil }
    }
}

/// The first thing anyone reads here. Two ways back are all there is to learn.
struct GreetingCard: View {
    let model: NotchModel
    let greeting: NotchModel.Greeting
    @State private var isPleased = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 7) {
                Text(greeting.title).font(.system(size: 21, weight: .semibold)).tracking(-0.3).foregroundStyle(NotchTheme.ink)
                Text(greeting.text).font(.system(size: 13)).foregroundStyle(NotchTheme.inkSoft)
                if greeting.kind == .newPets {
                    HStack(spacing: 8) {
                        Button("Add all five", action: add).buttonStyle(PillButtonStyle(kind: .primary))
                        Button("No thanks") { model.endGreeting() }.buttonStyle(PillButtonStyle())
                    }
                    .padding(.top, 7)
                } else {
                    Text(model.geometry.triggerZone == nil ? "Press \(HotKey.label) from anywhere to see them again."
                         : "Rest the pointer on the notch for a second, or press \(HotKey.label), to see them again.")
                        .font(.system(size: 13)).foregroundStyle(NotchTheme.muted)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, alignment: .leading)
            switch greeting.kind {
            case .hello: Button("Got it") { model.endGreeting() }.buttonStyle(PillButtonStyle(kind: .primary))
            case .noAgent: Button("See agents") { model.actions.agentSettings() }.buttonStyle(PillButtonStyle(kind: .primary))
            case .newPets: Newcomers(arePleased: isPleased)
            }
        }
        .padding(.horizontal, 24)
        .frame(maxHeight: .infinity)
    }

    /// They jump for joy first, and then they go up to the others.
    private func add() {
        guard !isPleased else { return }
        isPleased = true
        DispatchQueue.main.asyncAfter(deadline: .now() + (reduceMotion ? 0 : 0.7)) { model.actions.addStarters() }
    }
}

/// Our five, side by side. They wave one after the other, and rest in between.
private struct Newcomers: View {
    let arePleased: Bool
    @State private var turn = -1

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(Welcome.starters.enumerated()), id: \.element) { place, slug in
                SpriteView(slug: slug, state: arePleased ? .jumping : place == turn ? .waving : .idle).frame(width: 62, height: 62)
            }
        }
        .accessibilityHidden(true)
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(0.9))
                turn = (turn + 1) % (Welcome.starters.count + 3)
            }
        }
    }
}

/// One pet, opened: what it is doing, for how long, and what it has used.
struct PetDetail: View {
    let model: NotchModel
    let pet: NotchModel.Pet

    var body: some View {
        HStack(spacing: 20) {
            ZStack {
                StatusRing(tint: NSColor(hex: pet.status.hex), isTurning: pet.status == .working)
                SpriteView(slug: pet.sprite, state: pet.status.sprite).frame(width: 72, height: 72)
            }
            .frame(width: 92, height: 92)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 0) {
                    Text(pet.word).contentTransition(.opacity)
                    if pet.status == .working { Text("…").foregroundStyle(NotchTheme.muted) }
                }
                .font(.system(size: 26, weight: .semibold)).tracking(-0.5)
                .foregroundStyle(NotchTheme.ink).lineLimit(1).minimumScaleFactor(0.7)
                Text(pet.caption).font(.system(size: 15)).foregroundStyle(NotchTheme.muted).lineLimit(1)
                TurnMeta(startedAt: pet.startedAt, endedAt: pet.endedAt, usage: pet.usage, spelledOut: true)
                    .font(.system(size: 12)).monospacedDigit().foregroundStyle(NotchTheme.muted.opacity(0.85))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if !pet.steps.isEmpty { StepTrail(steps: pet.steps).frame(width: 196) }
            VStack(spacing: 8) {
                if let elsewhere = pet.elsewhere {
                    if let app = elsewhere.app {
                        Button("Go to \(app)") { model.actions.goTo(pet.id) }.buttonStyle(PillButtonStyle(kind: .primary))
                    }
                } else {
                    Button("Open chat") { model.show(.chat) }.buttonStyle(PillButtonStyle(kind: .primary))
                }
                if pet.status == .working, pet.elsewhere == nil {
                    Button("Stop") { model.actions.stop(pet.id) }.buttonStyle(PillButtonStyle())
                }
            }
        }
        .padding(.horizontal, 22)
        .frame(maxHeight: .infinity)
    }
}

/// The last three things a pet did. Older ones fade, so the eye lands on now.
struct StepTrail: View {
    let steps: [NotchModel.Step]

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                HStack(spacing: 8) {
                    Image(systemName: step.work.symbol).font(.system(size: 10, weight: .medium)).frame(width: 14)
                    Text(step.text).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(NotchTheme.inkSoft)
                .opacity([0.38, 0.62, 1][max(0, 3 - steps.count + i)])
            }
        }
        .padding(.leading, 16)
        .overlay(alignment: .leading) { Rectangle().fill(NotchTheme.hairline).frame(width: 1) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Recent steps: " + steps.map(\.text).joined(separator: ", "))
    }
}

// MARK: - Asking

/// An agent waiting for the user. The full command is always readable, and
/// nothing is ever allowed by itself.
struct AskCard: View {
    let model: NotchModel
    let pet: NotchModel.Pet
    let ask: NotchModel.Ask
    @State private var answers: [String: Set<String>] = [:]
    @State private var step = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: PetStatus.needsYou.symbol).font(.system(size: 13)).foregroundStyle(PetStatus.needsYou.color)
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(NotchTheme.ink).lineLimit(2)
                Spacer()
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
            .strokeBorder(PetStatus.needsYou.color.opacity(0.35), lineWidth: 1))
    }

    private var title: String {
        switch ask.request.kind {
        case .plan: return "\(pet.name) has a plan"
        case .questions(let q): return q[min(step, q.count - 1)].text
        case .tool:
            let tool = ask.request.tool
            let wish = switch StatusWords.work(forTool: tool) {
            case .running: "run a command"
            case .editing: tool == "Delete" ? "delete a file" : tool == "Move" ? "move a file" : "change a file"
            case .reading: "read a file"
            case .web:     "go online"
            default:       "use \(tool)"
            }
            return "\(pet.name) wants to \(wish)"
        }
    }

    private var tool: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                Text(ask.request.detail.isEmpty ? ask.request.tool : ask.request.detail)
                    .font(.system(size: 12.5, design: .monospaced)).foregroundStyle(NotchTheme.inkSoft)
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10)
            }
            .frame(height: 50)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(NotchTheme.ground))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(NotchTheme.hairline, lineWidth: 1))
            HStack(spacing: 8) {
                Spacer()
                Button("Deny") { model.actions.decide(ask, .deny) }.buttonStyle(PillButtonStyle())
                if ask.request.chatRule != nil {
                    Button("Allow in this chat") { model.actions.decide(ask, .allowForChat) }.buttonStyle(PillButtonStyle())
                }
                Button("Allow once") { model.actions.decide(ask, .allow) }.buttonStyle(PillButtonStyle(kind: .primary))
            }
        }
    }

    private func planBody(_ plan: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                Text(MarkdownText.inline(plan)).font(.system(size: 13)).foregroundStyle(NotchTheme.inkSoft)
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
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

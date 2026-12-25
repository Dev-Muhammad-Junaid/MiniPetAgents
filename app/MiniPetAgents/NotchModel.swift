import SwiftUI
import Observation

/// Everything the notch shows. The views only read it and call its actions;
/// NotchCommandCentre keeps it in step with the pets.
@Observable
final class NotchModel {

    enum Mode: Int, CaseIterable, Identifiable {
        case pets, chat, activity
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .pets:     return "Pets"
            case .chat:     return "Chat"
            case .activity: return "Activity"
            }
        }
        var symbol: String {
            switch self {
            case .pets:     return ""  // Drawn by PetMark.
            case .chat:     return "bubble.left"
            case .activity: return "waveform.path.ecg"
            }
        }
    }

    struct Pet: Identifiable, Equatable {
        /// The pack's folder name.
        let id: String
        var name: String
        var provider: AgentProvider
        var folder: String
        var status: PetStatus = .idle
        var word = "Ready"
        /// The same, short enough for the closed shelf.
        var shortWord = "Ready"
        var caption = ""
        /// The last few things it did this turn, oldest first.
        var steps: [Step] = []
        var startedAt: Date?
        var endedAt: Date?
        var usage: TurnUsage?
        /// Whose sprites to play, when that is not its own pack.
        var look: String?
        /// Set for a session started outside this app.
        var elsewhere: Elsewhere?

        var sprite: String { look ?? id }
    }

    /// `app` is nil when it runs where no window can be brought forward.
    struct Elsewhere: Equatable { let app: String? }

    struct Step: Equatable {
        let work: StatusWords.Work
        let text: String
    }

    struct Row: Identifiable, Equatable {
        let id: String
        var pet: String
        var petName: String
        var provider: AgentProvider
        var status: PetStatus
        var word = ""
        var text: String
        var startedAt: Date?
        var endedAt: Date?
        var usage: TurnUsage?
        var remedy: ActivityStore.Remedy?
        var look: String?
    }

    struct Line: Identifiable, Equatable {
        enum Kind { case user, reply, tool, error, note }
        let id: Int
        let kind: Kind
        let text: String
    }

    /// What was said, and with which pet, so that nobody's words are ever shown
    /// as another's.
    struct Talk: Equatable {
        var pet: String?
        var lines: [Line] = []
    }

    struct Ask: Identifiable {
        let pet: String
        let request: PermissionRequest
        var id: String { request.id }
    }

    /// Why the shelf opened without being asked to.
    struct Notice: Equatable {
        let pet: String
        let status: PetStatus
    }

    /// The front pet on its way from one place to another. While it travels it
    /// is drawn by the root view, playing its own run frames, and the places it
    /// leaves and arrives at stay empty.
    struct Flight: Equatable {
        let id: Int
        let pet: String
        let state: PetState
    }

    /// Where the front pet stands, from the top centre of the shelf.
    struct Perch: Equatable {
        var x: CGFloat
        var y: CGFloat
        var size: CGFloat
    }

    /// A card under the pets, until it is answered. The first launch has one, and
    /// so do our pets when they introduce themselves to someone who has others.
    struct Greeting: Equatable {
        enum Kind { case hello, noAgent, newPets }
        let kind: Kind
        let title: String
        let text: String
    }

    struct Actions {
        /// Run a change with the panel's animation. The perch is where the
        /// front pet will stand afterwards.
        var animate: (Perch?, @escaping () -> Void) -> Void = { $1() }
        var send: (String, String) -> Void = { _, _ in }
        var stop: (String) -> Void = { _ in }
        /// Bring the app a session runs in to the front.
        var goTo: (String) -> Void = { _ in }
        var newChat: (String) -> Void = { _ in }
        var decide: (Ask, PermissionDecision) -> Void = { _, _ in }
        var fix: (ActivityStore.Remedy) -> Void = { _ in }
        var addPet: () -> Void = {}
        var settings: () -> Void = {}
        var quit: () -> Void = {}
        var dismiss: () -> Void = {}
        var expand: () -> Void = {}
        /// The panel may need a new height, or the front pet changed.
        var layoutChanged: () -> Void = {}
        var carouselMoved: () -> Void = {}
        /// Another pet is now the nearest one.
        var frontChanged: () -> Void = {}
        var callHome: () -> Void = {}
        var petSettings: (String) -> Void = { _ in }
        var agentSettings: () -> Void = {}
        var addStarters: () -> Void = {}
        /// Our pets have had their answer.
        var introduced: () -> Void = {}
        var draftChanged: () -> Void = {}
    }

    var geometry: NotchGeometry
    var stage: NotchStages.Stage = .hidden
    private(set) var mode: Mode = .pets
    /// Choosing a pet and watching one work are different jobs, so the detail
    /// only appears once a pet is opened.
    private(set) var isPetOpen = false
    private(set) var carousel = CarouselPhysics()
    /// Counts up, so each mode's view is stacked above the one it replaces.
    private(set) var modeChanges = 0
    /// Kept apart from `carousel`, which changes on every frame of a swipe.
    /// Views that only care who is in front are then redrawn once per pet.
    private(set) var selection = 0
    private(set) var pets: [Pet] = []
    /// Pets currently out on the desktop, and so not shown here.
    var awayCount = 0
    var rows: [Row] = []
    var totals = ActivityStore.Totals()
    var talk = Talk()
    var asks: [Ask] = []
    var notice: Notice?
    var plan: PlanUsage?
    var isDemo = false
    var flight: Flight?
    var greeting: Greeting?
    private var drafts: [String: String] = [:]
    @ObservationIgnored var actions = Actions()

    init(geometry: NotchGeometry) { self.geometry = geometry }

    // MARK: Reading

    var front: Pet? {
        pets.indices.contains(selection) ? pets[selection] : nil
    }

    var frontAsk: Ask? { front.flatMap(ask) }

    /// Whose card and words are on show: the pet in front, except in the one
    /// picture where the row has reached the next pet and the words have not.
    var speaker: Pet? { pets.first { $0.id == talk.pet } ?? front }

    func ask(of pet: Pet) -> Ask? { asks.first { $0.pet == pet.id } }

    /// The pet the closed shelf speaks for: whoever caused the notice, else
    /// whoever most needs attention, else the one last chosen.
    var spokesPet: Pet? {
        if let notice, let pet = pets.first(where: { $0.id == notice.pet }) { return pet }
        guard let top = pets.max(by: { $0.status.urgency < $1.status.urgency }),
              top.status.urgency > (front?.status.urgency ?? 0) else { return front }
        return top
    }

    var draft: String {
        get { front.flatMap { drafts[$0.id] } ?? "" }
        set {
            guard let id = front?.id, drafts[id, default: ""] != newValue else { return }
            drafts[id] = newValue
            actions.draftChanged()
        }
    }

    var perch: Perch? { perch(in: stage, mode) }

    /// Nil where the front pet has no place of its own.
    func perch(in stage: NotchStages.Stage, _ mode: Mode) -> Perch? {
        switch stage {
        case .hidden: return nil
        case .resting:
            let size = geometry.restingSize
            return Perch(x: -size.width / 2 + RestingView.leading + RestingView.petSize / 2,
                         y: size.height / 2, size: RestingView.petSize)
        case .expanded:
            switch mode {
            case .pets: return Perch(x: 0, y: Self.chromeHeight + 14 + CarouselView.centreY, size: NotchTheme.heroSize)
            case .chat:
                let width = geometry.expandedSize(height: 0).width
                return Perch(x: -width / 2 + 14 + 16 + 16, y: Self.chromeHeight + 27, size: 32)
            case .activity: return nil
            }
        }
    }

    static let chromeHeight: CGFloat = 54
    static let rosterHeight: CGFloat = 196
    static let rowHeight: CGFloat = 52
    static let maxRows = 6
    private static let bottom: CGFloat = 14

    var expandedHeight: CGFloat {
        let bottom = Self.bottom
        guard !pets.isEmpty else { return Self.chromeHeight + 168 + bottom }
        switch mode {
        case .pets:
            return Self.chromeHeight + Self.rosterHeight + (isPetOpen || greeting != nil ? 12 + detailHeight : 0) + bottom
        case .chat:
            return Self.chromeHeight + 360 + bottom
        case .activity:
            guard !rows.isEmpty else { return Self.chromeHeight + 150 + bottom }
            let shown = CGFloat(min(rows.count, Self.maxRows))
            let hasBoth = rows.contains { $0.endedAt == nil } && rows.contains { $0.endedAt != nil }
            return Self.chromeHeight + shown * Self.rowHeight + (hasBoth ? 48 : 24) + 16 + bottom
        }
    }

    /// Height of the card at the top of the current mode.
    var surfaceHeight: CGFloat {
        switch mode {
        case .pets:            return Self.rosterHeight
        case .chat, .activity: return expandedHeight - Self.chromeHeight - 14
        }
    }

    /// Never so high that the buttons at its end leave a small display.
    var detailHeight: CGFloat {
        guard greeting == nil || isPetOpen, let ask = frontAsk else { return 132 }
        return min(AskCard.height(of: ask.request), geometry.tallest - Self.chromeHeight - Self.rosterHeight - 12 - Self.bottom)
    }

    var shelfSize: CGSize {
        switch stage {
        case .hidden:   return geometry.hiddenSize
        case .resting:  return geometry.restingSize
        case .expanded: return geometry.expandedSize(height: expandedHeight)
        }
    }

    // MARK: Moving around

    /// Every change to the row goes through here so `selection` keeps up.
    func move(_ change: (inout CarouselPhysics) -> Void) {
        change(&carousel)
        guard carousel.selection != selection else { return }
        // The next pet's card may be another height, and the shelf grows or
        // shrinks to fit it. The pets themselves are already moving.
        withAnimation(stage == .expanded ? NotchMotion.morph : nil) { selection = carousel.selection }
        actions.frontChanged()
    }

    /// Replace the roster, keeping the same pet in front if it is still here.
    func setPets(_ new: [Pet], front: String?) {
        let sameRoster = new.map(\.id) == pets.map(\.id)
        if new != pets { pets = new }
        guard !sameRoster else { return }
        let keep = front.flatMap { id in new.firstIndex { $0.id == id } } ?? 0
        move { $0.setCount(new.count, keeping: keep) }
    }

    func show(_ newMode: Mode) {
        guard newMode != mode else { return }
        modeChanges += 1
        actions.animate(perch(in: stage, newMode)) { self.mode = newMode }
        actions.layoutChanged()
    }

    func endGreeting() {
        if greeting?.kind == .newPets { actions.introduced() }
        actions.animate(perch) { self.greeting = nil }
        actions.layoutChanged()
    }

    func openPet(_ open: Bool) {
        guard open != isPetOpen else { return }
        actions.animate(perch) { self.isPetOpen = open }
        actions.layoutChanged()
    }

    func select(_ index: Int) {
        guard pets.indices.contains(index), index != selection || carousel.isMoving else { return }
        move { $0.select(index) }
        actions.carouselMoved()
    }

    func select(id: String) {
        if let i = pets.firstIndex(where: { $0.id == id }) { select(i) }
    }

    /// Put a pet in front at once, for when nobody would see the row move.
    func bringToFront(_ id: String) {
        guard let i = pets.firstIndex(where: { $0.id == id }) else { return }
        move { $0.select(i); $0.finish() }
    }

    func step(_ by: Int) {
        guard pets.count > 1 else { return }
        move { $0.step(by: by) }
        actions.carouselMoved()
    }

    func sendDraft() {
        guard let pet = front else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, pet.status != .working, pet.status != .needsYou else { return }
        draft = ""
        actions.send(pet.id, text)
    }

    // MARK: Building from the real app

    static func pet(from installed: InstalledPet) -> Pet {
        let talk = PetConversation.of(installed.slug)
        let home = NSHomeDirectory()
        let folder = talk.workingDirectory.map { url -> String in
            url.path == home ? "~" : url.path.replacingOccurrences(of: home + "/", with: "~/")
        } ?? "~"
        let (word, caption) = describe(talk)
        let short = talk.status == .working
            ? StatusWords.shortWord(for: StatusWords.work(forTool: talk.tool?.name), seed: talk.turnId) : word
        return Pet(id: installed.slug,
                   name: installed.displayName,
                   provider: talk.provider, folder: folder, status: talk.status,
                   word: word, shortWord: short, caption: caption,
                   steps: talk.steps.suffix(3).map {
                       Step(work: StatusWords.work(forTool: $0.tool), text: plainly($0.tool, $0.detail))
                   },
                   startedAt: talk.turnStartedAt, endedAt: talk.turnEndedAt, usage: talk.usage)
    }

    static func pet(from s: SessionWatcher.Session) -> Pet {
        let work = StatusWords.work(forTool: s.steps.last?.tool), word: String, caption: String
        let doing = s.steps.last.map { plainly($0.tool, $0.detail) }
        switch s.status {
        case .working:  (word, caption) = (StatusWords.word(for: work, seed: s.turn), doing ?? "Working \(s.place)")
        case .needsYou: (word, caption) = ("Needs you", "Waiting \(s.place)")
        case .done:     (word, caption) = ("Done", s.lastWords ?? "Finished \(s.place)")
        case .failed:   (word, caption) = ("Failed", s.lastWords ?? "Stopped \(s.place)")
        default:        (word, caption) = ("Ready", "Open \(s.place)")
        }
        let home = NSHomeDirectory()
        return Pet(id: s.id, name: s.name, provider: .claude,
                   folder: s.folder == home ? "~" : s.folder.replacingOccurrences(of: home + "/", with: "~/"),
                   status: s.status, word: word,
                   shortWord: s.status == .working ? StatusWords.shortWord(for: work, seed: s.turn) : word, caption: caption,
                   steps: s.steps.map { Step(work: StatusWords.work(forTool: $0.tool), text: plainly($0.tool, $0.detail)) },
                   startedAt: s.startedAt, endedAt: s.endedAt, look: s.look, elsewhere: .init(app: s.host?.name))
    }

    /// Only what is going on now. What a session did before is its own record.
    static func row(from s: SessionWatcher.Session) -> Row? {
        guard s.status == .working || s.status == .needsYou else { return nil }
        let p = pet(from: s)
        return Row(id: s.id, pet: s.id, petName: s.name, provider: .claude, status: s.status, word: p.word,
                   text: p.caption, startedAt: s.startedAt, look: s.look)
    }

    static func describe(_ talk: PetConversation) -> (word: String, caption: String) {
        switch talk.status {
        case .idle:
            return ("Ready", talk.messages.last { $0.role == .assistant }
                .map { ActivityStore.firstLine($0.text) } ?? "Nothing on the go")
        case .working:
            let work = StatusWords.work(forTool: talk.tool?.name)
            return (StatusWords.word(for: work, seed: talk.turnId), plainly(talk.tool?.name, talk.tool?.detail))
        case .needsYou:
            return ("Needs you", talk.pending.first.map { plainly($0.tool, $0.detail) } ?? "")
        case .done:
            return ("Done", talk.messages.last { $0.role == .assistant }
                .map { ActivityStore.firstLine($0.text) } ?? "Finished")
        case .failed:
            return ("Failed", ActivityStore.shortFailure(talk.failure ?? "Something went wrong"))
        case .stopped:
            return ("Stopped", "You stopped this one")
        }
    }

    /// The facts under the playful word, from what the CLI reported.
    static func plainly(_ tool: String?, _ detail: String?) -> String {
        if let tool, ToolName.isFromServer(tool) { return "Using \(ToolName.plain(tool))" }
        let raw = detail?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let one = raw.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let file = one.hasPrefix("/") || one.hasPrefix("~") ? (one as NSString).lastPathComponent : one
        switch StatusWords.work(forTool: tool) {
        case .thinking:   return "Thinking"
        case .reading:    return file.isEmpty ? "Reading" : "Reading \(file)"
        case .searching:  return one.isEmpty ? "Searching" : "Searching for \(one)"
        case .editing:    return file.isEmpty ? "Editing files" : "Editing \(file)"
        case .running:    return one.isEmpty ? "Running a command" : "Running \(one)"
        case .web:        return one.isEmpty ? "Looking online" : "Looking up \(one)"
        case .planning:   return "Planning the work"
        case .delegating: return one.isEmpty ? "Working with helpers" : "Helpers: \(one)"
        }
    }

    static func row(from r: ActivityStore.Record, names: [String: String]) -> Row {
        let status: PetStatus
        switch r.state {
        case .live:        status = PetConversation.of(r.petSlug).status == .needsYou ? .needsYou : .working
        case .done:        status = .done
        case .failed:      status = .failed
        case .interrupted: status = .stopped
        }
        let work = StatusWords.work(forTool: r.lastTool)
        return Row(id: r.id.uuidString, pet: r.petSlug, petName: names[r.petSlug] ?? r.petSlug,
                   provider: r.provider, status: status,
                   word: r.state == .live ? StatusWords.word(for: work, seed: r.id) : "",
                   text: r.state == .live ? plainly(r.lastTool, r.lastToolDetail) : r.activity,
                   startedAt: r.startedAt, endedAt: r.state == .live ? nil : (r.endedAt ?? r.startedAt),
                   usage: r.usage, remedy: r.remedy)
    }

    static func lines(from talk: PetConversation) -> [Line] {
        var out: [Line] = []
        for m in talk.messages.suffix(80) {
            let kind: Line.Kind
            switch m.role {
            case .user:       kind = .user
            case .assistant:  kind = .reply
            case .error:      kind = .error
            case .toolUse:    kind = .tool
            case .toolResult: continue
            }
            out.append(Line(id: out.count, kind: kind, text: m.text))
        }
        if !talk.streaming.isEmpty {
            out.append(Line(id: out.count, kind: .reply, text: talk.streaming))
        }
        return out
    }
}

/// "14s", "1m 12s", "2h 05m"
func shortDuration(_ seconds: TimeInterval) -> String {
    let s = max(0, Int(seconds.rounded(.down)))
    if s < 60 { return "\(s)s" }
    if s < 3600 { return String(format: "%dm %02ds", s / 60, s % 60) }
    return String(format: "%dh %02dm", s / 3600, (s % 3600) / 60)
}

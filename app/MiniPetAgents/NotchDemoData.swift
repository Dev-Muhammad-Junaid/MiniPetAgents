import Foundation

/// Seeded content for the notch, so the whole surface can be seen without
/// several agents actually being mid-turn.
///
/// It fills the notch's model directly and never touches a conversation or the
/// activity store, so nothing invented can be mistaken for a real record later.
/// The pets are the user's own. Only what they are doing is made up, and the
/// panel says so.
enum NotchDemoData {
    private static let key = "app.notchDemoMode"

    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set {
            UserDefaults.standard.set(newValue, forKey: key)
            sentLines = []
            hasAnswered = false
        }
    }

    private static var began = Date()
    private static var sentLines: [String] = []
    private static var hasAnswered = false

    static func sent(_ text: String) { sentLines.append(text) }
    static func answered() { hasAnswered = true }

    /// Start the clocks again, so a snapshot always shows the same times.
    static func reset(at date: Date = Date()) {
        began = date
        sentLines = []
        hasAnswered = false
    }

    private struct Part {
        let provider: AgentProvider, folder: String, status: PetStatus
        let word: String, caption: String
        let started: TimeInterval, ended: TimeInterval?
        let usage: TurnUsage?
        var steps: [NotchModel.Step] = []
    }

    private static func usage(_ input: Int, _ output: Int, _ cost: Double?) -> TurnUsage {
        TurnUsage(inputTokens: input, outputTokens: output, costUSD: cost)
    }

    private static var cast: [Part] {
        [
            Part(provider: .codex, folder: "~/Projects/api", status: .working,
                 word: "Spelunking", caption: "Running npm test",
                 started: -14, ended: nil, usage: usage(1_640, 460, 0.04),
                 steps: [.init(work: .reading, text: "Reading PetPack.swift"),
                         .init(work: .editing, text: "Editing PetPack.swift"),
                         .init(work: .running, text: "Running npm test")]),
            Part(provider: .claude, folder: "~/Projects/web", status: hasAnswered ? .working : .needsYou,
                 word: hasAnswered ? "Burrowing" : "Needs you", caption: "Running git push origin main",
                 started: -46, ended: nil, usage: usage(3_100, 900, nil)),
            Part(provider: .cursor, folder: "~/Projects/ios", status: .done,
                 word: "Done", caption: "Added dark mode to the settings screen",
                 started: -190, ended: -118, usage: usage(6_300, 2_100, 0.11)),
            Part(provider: .copilot, folder: "~/Notes", status: .failed,
                 word: "Failed", caption: "Not signed in to Copilot",
                 started: -240, ended: -238, usage: nil),
            Part(provider: .claude, folder: "~", status: .idle,
                 word: "Ready", caption: "Nothing on the go",
                 started: 0, ended: 0, usage: nil),
        ]
    }

    static func fill(_ model: NotchModel, front: String?) {
        let installed = PetLibrary.shared.pets
        let pets = installed.enumerated().map { i, pet -> NotchModel.Pet in
            let p = cast[i % cast.count]
            return NotchModel.Pet(id: pet.slug, name: pet.displayName, provider: p.provider, folder: p.folder,
                                  status: p.status, word: p.word, shortWord: p.word, caption: p.caption,
                                  steps: p.steps,
                                  startedAt: p.status == .idle ? nil : began.addingTimeInterval(p.started),
                                  endedAt: p.ended.map { began.addingTimeInterval($0) }, usage: p.usage)
        }
        model.setPets(pets, front: front)
        model.awayCount = 0
        model.rows = rows(for: pets)
        model.totals = ActivityStore.Totals(turns: 6, failures: 1, tokens: 36_500, costUSD: 0.43)
        model.plan = PlanUsage(fiveHour: .init(used: 0.38, resetsAt: nil), week: .init(used: 0.21, resetsAt: nil))
        model.lines = lines(for: model.front)
        model.asks = hasAnswered ? [] : pets.filter { $0.status == .needsYou }.map {
            NotchModel.Ask(pet: $0.id, request: PermissionRequest(
                id: "demo-" + $0.id, provider: $0.provider, tool: "Bash",
                input: ["command": "git push origin main", "description": "Push the finished branch"],
                suggestions: [["type": "addRules"]]))
        }
    }

    private static func rows(for pets: [NotchModel.Pet]) -> [NotchModel.Row] {
        guard !pets.isEmpty else { return [] }
        func at(_ i: Int) -> NotchModel.Pet { pets[i % pets.count] }
        var out: [NotchModel.Row] = []
        func add(_ i: Int, _ status: PetStatus, _ text: String, word: String = "",
                 from: TimeInterval, to: TimeInterval?, _ use: TurnUsage?, remedy: ActivityStore.Remedy? = nil) {
            out.append(NotchModel.Row(id: "demo-\(out.count)", pet: at(i).id, petName: at(i).name,
                                      provider: at(i).provider, status: status, word: word, text: text,
                                      startedAt: began.addingTimeInterval(from),
                                      endedAt: to.map { began.addingTimeInterval($0) }, usage: use, remedy: remedy))
        }
        add(0, .working, "Running npm test", word: "Spelunking", from: -14, to: nil, usage(1_640, 460, 0.04))
        add(1, hasAnswered ? .working : .needsYou, "Running git push origin main",
            word: hasAnswered ? "Burrowing" : "Waiting for you", from: -46, to: nil, usage(3_100, 900, nil))
        add(2, .done, "Added dark mode to the settings screen", from: -190, to: -118, usage(6_300, 2_100, 0.11))
        add(3, .failed, "Not signed in to Copilot", from: -240, to: -238, nil, remedy: .signIn(at(3).provider))
        add(0, .done, "All 169 checks pass. The two failures were blank frames.", from: -620, to: -436, usage(17_800, 4_200, 0.28))
        add(4, .stopped, "Stopped", from: -900, to: -859, nil)
        return out
    }

    private static func lines(for pet: NotchModel.Pet?) -> [NotchModel.Line] {
        guard let pet else { return [] }
        var out: [NotchModel.Line] = []
        func say(_ kind: NotchModel.Line.Kind, _ text: String) { out.append(.init(id: out.count, kind: kind, text: text)) }
        switch pet.status {
        case .working, .stopped:
            say(.user, "Run the test suite and tell me what broke")
            say(.tool, "Bash: npm test")
            say(.reply, "Two of 169 checks failed, both in the **sprite loader**. They read past the end of a row, into blank cells.")
            say(.user, "Fix it and run them again")
        case .needsYou:
            say(.user, "Tidy up the branch and push it")
            say(.tool, "Bash: git rebase main")
            say(.reply, "Rebased onto `main` with no conflicts. Ready to push.")
        case .done:
            say(.user, "Add dark mode to the settings screen")
            say(.tool, "Edit: SettingsView.swift")
            say(.reply, "Done. The screen follows the system setting, and I checked both looks.")
        case .failed:
            say(.user, "Summarise my notes from Tuesday")
            say(.error, "Not signed in to Copilot")
        case .idle:
            break
        }
        for text in sentLines {
            say(.user, text)
            say(.reply, "This is demo data, so nobody is listening. Turn it off in Settings to talk to your pets.")
        }
        return out
    }
}

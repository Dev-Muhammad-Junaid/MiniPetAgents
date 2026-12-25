import AppKit
import Carbon.HIToolbox
import ServiceManagement

// The small services the notch leans on.

// MARK: - Settings

enum NotchSettings {
    static let didChange = Notification.Name("NotchSettings.didChange")
    private static let store = UserDefaults.standard

    /// Whether the shelf opens by itself when a pet finishes or needs an answer.
    static var opensForNews: Bool {
        get { store.object(forKey: "notch.opensForNews") as? Bool ?? true }
        set { store.set(newValue, forKey: "notch.opensForNews"); announce() }
    }

    /// Seconds the pointer has to rest on the notch.
    static var hoverDelay: TimeInterval {
        get { store.object(forKey: "notch.hoverDelay") as? Double ?? 1.0 }
        set { store.set(newValue, forKey: "notch.hoverDelay"); announce() }
    }

    static var usesShortcut: Bool {
        get { store.object(forKey: "notch.usesShortcut") as? Bool ?? true }
        set { store.set(newValue, forKey: "notch.usesShortcut"); announce() }
    }

    /// Claude sessions started in a terminal, an editor or the Claude app.
    static var watchesSessions: Bool {
        get { store.object(forKey: "sessions.watch") as? Bool ?? true }
        set { store.set(newValue, forKey: "sessions.watch"); announce() }
    }

    /// On once the plugin is in Claude Code.
    static var answersSessions: Bool {
        get { store.bool(forKey: "sessions.answer") }
        set { store.set(newValue, forKey: "sessions.answer"); announce() }
    }

    private static func announce() { NotificationCenter.default.post(name: didChange, object: nil) }

    /// macOS keeps this, not us, so it is always read from there.
    static var opensAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSLog("Open at login could not be changed: \(error.localizedDescription)")
            }
            announce()
        }
    }
}

// MARK: - Shortcut

/// One system-wide shortcut, Control-Option-P. Registered through Carbon
/// because that is the only route that needs no Accessibility permission.
final class HotKey {
    static let label = "⌃⌥P"
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void

    init(action: @escaping () -> Void) { self.action = action }

    var isOn: Bool { ref != nil }

    /// False if another app already owns the shortcut.
    @discardableResult
    func enable() -> Bool {
        guard ref == nil else { return true }
        if handler == nil {
            var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, me in
                guard let me else { return noErr }
                Unmanaged<HotKey>.fromOpaque(me).takeUnretainedValue().action()
                return noErr
            }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), &handler)
        }
        let id = EventHotKeyID(signature: OSType(0x4D50_4147), id: 1) // "MPAG"
        return RegisterEventHotKey(UInt32(kVK_ANSI_P), UInt32(controlKey | optionKey), id,
                                   GetApplicationEventTarget(), 0, &ref) == noErr
    }

    func disable() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
    }

    deinit {
        disable()
        if let handler { RemoveEventHandler(handler) }
    }
}

// MARK: - Plan usage

/// How much of a plan is used, as the CLI itself reported it.
struct PlanUsage: Equatable {
    struct Window: Equatable { var used: Double; var resetsAt: Date? }
    var fiveHour: Window?
    var week: Window?
}

/// Claude sends its plan limits along with every reply. Reading them there
/// means never touching stored credentials or an undocumented endpoint.
final class PlanMeter {
    static let shared = PlanMeter()
    static let didChange = Notification.Name("PlanMeter.didChange")
    private(set) var claude: PlanUsage?

    func note(_ info: [String: Any]) {
        guard let usage = Self.read(info), usage != claude else { return }
        claude = usage
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    static func read(_ info: [String: Any]) -> PlanUsage? {
        guard let windows = info["unifiedWindows"] as? [String: Any] else { return nil }
        func window(_ key: String) -> PlanUsage.Window? {
            guard let w = windows[key] as? [String: Any], let used = (w["utilization"] as? NSNumber)?.doubleValue else { return nil }
            return .init(used: min(max(used, 0), 1),
                         resetsAt: (w["resetsAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) })
        }
        let usage = PlanUsage(fiveHour: window("five_hour"), week: window("seven_day"))
        return usage.fiveHour == nil && usage.week == nil ? nil : usage
    }
}

// MARK: - Signing in

/// Opens Terminal at a CLI's own sign-in command. The app never sees or asks
/// for a password: the CLI talks to its maker directly.
enum SignIn {
    static func command(for provider: AgentProvider) -> String {
        switch provider {
        case .claude:  return "claude auth login"
        case .codex:   return "codex login"
        case .copilot: return "copilot login"
        case .cursor:  return "cursor-agent login"
        case .gemini:  return "agy login"
        case .opencode: return "opencode auth login"
        }
    }

    static func start(_ provider: AgentProvider) {
        // A .command file opens in Terminal without asking for permission to
        // control it. The login shell gives it the user's own PATH.
        let script = """
        #!/bin/zsh -l
        export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
        clear
        echo "Signing in to \(provider.displayName)…"
        echo
        \(command(for: provider))
        echo
        echo "You can close this window and go back to your pets."
        """
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Sign in to \(provider.displayName).command")
        do {
            try script.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
            NSWorkspace.shared.open(url)
        } catch {
            NSLog("Could not open Terminal to sign in: \(error.localizedDescription)")
        }
    }
}

// MARK: - Sounds

enum Chime {
    enum Kind { case done, attention }
    private static let files = ["ping-aa.mp3", "ping-bb.mp3", "ping-cc.mp3", "ping-dd.mp3", "ping-ee.mp3",
                                "ping-ff.mp3", "ping-gg.mp3", "ping-hh.mp3", "ping-jj.m4a"]
    private static var last = ""
    /// Kept until the next one, or it could be freed while still playing.
    private static var playing: NSSound?

    static func play(_ kind: Kind) {
        guard WalkerCharacter.soundsEnabled else { return }
        switch kind {
        case .attention:
            playing = NSSound(named: "Tink")
        case .done:
            last = files.filter { $0 != last }.randomElement() ?? files[0]
            guard let url = Bundle.main.resourceURL?.appendingPathComponent("Sounds").appendingPathComponent(last) else { return }
            playing = NSSound(contentsOf: url, byReference: true)
        }
        playing?.play()
    }
}

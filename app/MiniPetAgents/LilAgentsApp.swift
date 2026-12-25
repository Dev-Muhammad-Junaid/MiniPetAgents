import SwiftUI
import AppKit
import Sparkle

@main
struct MiniPetAgentsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        Settings { EmptyView() }
    }
}

class AppDelegate: NSObject, NSApplicationDelegate {
    var controller: PetAgentsController?
    private var menuBar: MenuBarController?
    let updaterController = SPUStandardUpdaterController(startingUpdater: true,
                                                         updaterDelegate: nil,
                                                         userDriverDelegate: nil)

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Writing to a CLI that has just died must be an error, not a crash.
        signal(SIGPIPE, SIG_IGN)
        // Headless provider self-test. Runs the real session classes — argv,
        // streaming, output parsing, turn completion — and exits. No menubar,
        // no pets, no windows. See AgentSelfTest.
        if CommandLine.arguments.contains("--self-test-agents") {
            NSApp.setActivationPolicy(.prohibited)
            let args = CommandLine.arguments
            var only: [String]?
            if let i = args.firstIndex(of: "--only"), i + 1 < args.count {
                only = args[i + 1].split(separator: ",").map(String.init)
            }
            var timeout: TimeInterval = 180
            if let i = args.firstIndex(of: "--timeout"), i + 1 < args.count,
               let parsed = TimeInterval(args[i + 1]) {
                timeout = parsed
            }
            AgentSelfTest.run(only: only, timeout: timeout)
        }
        PuppetRenderer.warmUp()
        if CommandLine.arguments.contains("--self-test-features") {
            NSApp.setActivationPolicy(.prohibited)
            FeatureSelfTest.run()
        }
        if let i = CommandLine.arguments.firstIndex(of: "--film-tour"), CommandLine.arguments.count > i + 2 {
            return NotchSnapshots.tour(into: URL(fileURLWithPath: CommandLine.arguments[i + 1]), part: min(max(Int(CommandLine.arguments[i + 2]) ?? 1, 1), 5))
        }
        if CommandLine.arguments.contains("--self-test-sessions") { exit(SessionSelfTest.runLive()) }
        if CommandLine.arguments.contains("--self-test-approvals") {
            NSApp.setActivationPolicy(.prohibited)
            let args = CommandLine.arguments
            exit(ACPSelfTest.runLive(only: args.firstIndex(of: "--only").flatMap { $0 + 1 < args.count ? args[$0 + 1].split(separator: ",").map(String.init) : nil }))
        }
        if CommandLine.arguments.contains("--self-test-edges") {
            NSApp.setActivationPolicy(.prohibited)
            let args = CommandLine.arguments
            let named = args.firstIndex(of: "--provider").flatMap { $0 + 1 < args.count ? AgentProvider(rawValue: args[$0 + 1]) : nil }
            EdgeSelfTest.run(provider: named)
        }

        if let i = CommandLine.arguments.firstIndex(of: "--snapshot-notch"), i + 1 < CommandLine.arguments.count {
            NSApp.setActivationPolicy(.prohibited)
            return NotchSnapshots.run(into: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
        }
        if let i = CommandLine.arguments.firstIndex(of: "--self-test-petdex") {
            NSApp.setActivationPolicy(.prohibited)
            let args = CommandLine.arguments, word = args.dropFirst(i + 1).first.flatMap { $0.hasPrefix("-") ? nil : $0 } ?? "cat"
            let pictures = args.firstIndex(of: "--pictures").flatMap { $0 + 1 < args.count ? URL(fileURLWithPath: args[$0 + 1]) : nil }
            return PetdexSelfTest.run(word: word, pictures: pictures)
        }
        if CommandLine.arguments.contains("--time-notch") {
            NSApp.setActivationPolicy(.prohibited)
            return NotchSnapshots.film(into: nil)
        }
        if let i = CommandLine.arguments.firstIndex(of: "--film-notch"), i + 1 < CommandLine.arguments.count {
            NSApp.setActivationPolicy(.prohibited)
            let acts = CommandLine.arguments.dropFirst(i + 2).first.map { $0.split(separator: ",").compactMap { Int($0) } } ?? []
            return NotchSnapshots.film(into: URL(fileURLWithPath: CommandLine.arguments[i + 1]), only: Set(acts))
        }

        NSApp.setActivationPolicy(.accessory)
        PetLibrary.clearLegacyPinnedOrigins()
        controller = PetAgentsController()
        AddPetWindowController.shared.controller = controller
        BroadcastComposerController.shared.controller = controller
        SettingsWindowController.shared.controller = controller
        controller?.start()
        menuBar = MenuBarController(controller: controller) { [weak self] in
            if let page = Self.versionsPage() { NSWorkspace.shared.open(page) } else { self?.updaterController.checkForUpdates(nil) }
        }
    }

    /// Where to look for a new version by hand. Nil once the app has a feed to
    /// ask, which comes together with this key. See RELEASING.md.
    static func versionsPage(_ info: [String: Any]? = Bundle.main.infoDictionary) -> URL? {
        info?["SUPublicEDKey"] == nil ? URL(string: "https://github.com/Dev-Muhammad-Junaid/MiniPetAgents/releases") : nil
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Write the feed now rather than losing the last second of it to the
        // save coalescing window.
        ActivityStore.shared.flush()
        Petdex.shared.forgetPreviews()
        PetConversation.endAll()
    }
}

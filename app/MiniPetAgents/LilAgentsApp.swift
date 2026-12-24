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
        if CommandLine.arguments.contains("--self-test-features") {
            NSApp.setActivationPolicy(.prohibited)
            FeatureSelfTest.run()
        }
        if CommandLine.arguments.contains("--self-test-sessions") { exit(SessionSelfTest.runLive()) }
        if CommandLine.arguments.contains("--self-test-edges") {
            NSApp.setActivationPolicy(.prohibited)
            let args = CommandLine.arguments
            var provider = AgentProvider.codex
            if let i = args.firstIndex(of: "--provider"), i + 1 < args.count,
               let parsed = AgentProvider(rawValue: args[i + 1]) {
                provider = parsed
            }
            EdgeSelfTest.run(provider: provider)
        }

        if let i = CommandLine.arguments.firstIndex(of: "--snapshot-notch"), i + 1 < CommandLine.arguments.count {
            NSApp.setActivationPolicy(.prohibited)
            return NotchSnapshots.run(into: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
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

        // Writing to a CLI that has just died must be an error, not a crash.
        signal(SIGPIPE, SIG_IGN)
        NSApp.setActivationPolicy(.accessory)
        PetLibrary.clearLegacyPinnedOrigins()
        controller = PetAgentsController()
        PetGalleryWindowController.shared.controller = controller
        BroadcastComposerController.shared.controller = controller
        SettingsWindowController.shared.controller = controller
        controller?.start()
        menuBar = MenuBarController(controller: controller) { [weak self] in
            self?.updaterController.checkForUpdates(nil)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Write the feed now rather than losing the last second of it to the
        // save coalescing window.
        ActivityStore.shared.flush()
        PetConversation.endAll()
    }
}

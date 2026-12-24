import SwiftUI
import AppKit

final class SettingsWindowController {
    static let shared = SettingsWindowController()
    weak var controller: PetAgentsController?
    private var window: NSWindow?
    private let route = SettingsRoute()

    func show(_ page: SettingsRoute.Page? = nil, pet: String? = nil) {
        if let page { route.page = page }
        if let pet { route.pet = pet; route.page = .pets }
        if window == nil {
            let host = NSHostingController(rootView: SettingsView(route: route, controller: controller))
            let made = NSWindow(contentViewController: host)
            made.title = "Settings"
            made.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            made.setContentSize(NSSize(width: 720, height: 540))
            made.contentMinSize = NSSize(width: 640, height: 460)
            made.isReleasedWhenClosed = false
            made.appearance = NSAppearance(named: .darkAqua)
            made.center()
            window = made
        }
        AgentCheck.shared.run()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

@Observable
final class SettingsRoute {
    enum Page: String, CaseIterable, Identifiable {
        case general, pets, agents, about
        var id: String { rawValue }
        var title: String { self == .about ? "About" : rawValue.capitalized }
        var symbol: String {
            switch self {
            case .general: return "gearshape"
            case .pets:    return "pawprint"
            case .agents:  return "terminal"
            case .about:   return "info.circle"
            }
        }
    }
    var page: Page = .general
    var pet: String?
}

struct SettingsView: View {
    @Bindable var route: SettingsRoute
    let controller: PetAgentsController?

    var body: some View {
        NavigationSplitView {
            List(SettingsRoute.Page.allCases, selection: Binding(get: { route.page }, set: { if let p = $0 { route.page = p } })) { page in
                Label(page.title, systemImage: page.symbol).tag(page)
            }
            .navigationSplitViewColumnWidth(170)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Group {
                switch route.page {
                case .general: GeneralSettings(controller: controller)
                case .pets:    PetSettings(route: route, controller: controller)
                case .agents:  AgentSettings(controller: controller)
                case .about:   AboutSettings()
                }
            }
            .navigationTitle(route.page.title)
        }
    }
}

// MARK: - General

private struct GeneralSettings: View {
    let controller: PetAgentsController?
    @State private var opensAtLogin = NotchSettings.opensAtLogin
    @State private var opensForNews = NotchSettings.opensForNews
    @State private var usesShortcut = NotchSettings.usesShortcut
    @State private var hoverDelay = NotchSettings.hoverDelay
    @State private var sounds = WalkerCharacter.soundsEnabled
    @State private var demo = NotchDemoData.isEnabled
    @State private var display = -1
    @State private var chatStyle = PopoverTheme.current.name
    @State private var starters = Welcome.missing

    var body: some View {
        Form {
            Section {
                Picker("Open after the pointer rests for", selection: $hoverDelay) {
                    Text("Half a second").tag(0.5)
                    Text("One second").tag(1.0)
                    Text("Two seconds").tag(2.0)
                }
                Toggle("Open with \(HotKey.label) from anywhere", isOn: $usesShortcut)
                Toggle(isOn: $opensForNews) {
                    Text("Open when a pet has news")
                    Text("A small strip beside the notch when a pet finishes or needs an answer.")
                }
                if NSScreen.screens.count > 1 {
                    Picker("Show on", selection: $display) {
                        Text("The display with the notch").tag(-1)
                        ForEach(Array(NSScreen.screens.enumerated()), id: \.offset) { i, s in Text(s.localizedName).tag(i) }
                    }
                }
            } header: { Text("Notch") }

            Section {
                Toggle("Open at login", isOn: $opensAtLogin)
                Toggle("Sounds", isOn: $sounds)
                Toggle(isOn: $demo) {
                    Text("Demo data")
                    Text("Fill the notch with example work. Your own history is not touched.")
                }
            } header: { Text("App") }

            if !starters.isEmpty {
                Section {
                    LabeledContent {
                        Button("Add") { Welcome.install(starters); starters = Welcome.missing }
                    } label: {
                        Text("Original pets")
                        Text("Pip, Moss, Ember, Iris and Bolt, drawn for this app.")
                    }
                }
            }

            Section {
                Picker("Chat window", selection: $chatStyle) {
                    ForEach(PopoverTheme.allThemes.map(\.name), id: \.self) { Text($0).tag($0) }
                }
            } header: { Text("Pets on the desktop") }
        }
        .formStyle(.grouped)
        .onAppear { display = controller?.pinnedScreenIndex ?? -1 }
        .onChange(of: opensAtLogin) { NotchSettings.opensAtLogin = opensAtLogin; opensAtLogin = NotchSettings.opensAtLogin }
        .onChange(of: opensForNews) { NotchSettings.opensForNews = opensForNews }
        .onChange(of: usesShortcut) { NotchSettings.usesShortcut = usesShortcut }
        .onChange(of: hoverDelay) { NotchSettings.hoverDelay = hoverDelay }
        .onChange(of: sounds) { WalkerCharacter.soundsEnabled = sounds }
        .onChange(of: demo) { NotchDemoData.isEnabled = demo; controller?.notch?.refresh() }
        .onChange(of: display) { controller?.pin(display) }
        .onChange(of: chatStyle) {
            if let theme = PopoverTheme.allThemes.first(where: { $0.name == chatStyle }) { controller?.useChatStyle(theme) }
        }
    }
}

// MARK: - Pets

private struct PetSettings: View {
    @Bindable var route: SettingsRoute
    let controller: PetAgentsController?
    @State private var pets = PetLibrary.shared.pets.map(\.slug)

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(pets, id: \.self) { slug in
                        let isOn = slug == chosen
                        Button { route.pet = slug } label: {
                            VStack(spacing: 4) {
                                SpriteView(slug: slug, state: .idle, isPlaying: isOn).frame(width: 52, height: 52)
                                Text(PetLibrary.shared.pet(slug: slug)?.displayName ?? slug)
                                    .font(.system(size: 11)).lineLimit(1).frame(width: 72)
                            }
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(isOn ? Color.white.opacity(0.1) : .clear))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                    IconButton(symbol: "plus", label: "Add a pet", size: 36) { PetGalleryWindowController.shared.show() }
                        .padding(.horizontal, 12)
                }
                .padding(.horizontal, 20).padding(.vertical, 10)
            }
            if let slug = chosen, let pet = PetLibrary.shared.pet(slug: slug) {
                PetForm(pet: pet, controller: controller).id(slug)
            } else {
                ContentUnavailableView("No pets yet", systemImage: "pawprint",
                                       description: Text("Add one from the gallery to begin."))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: PetLibrary.didChange)) { _ in
            pets = PetLibrary.shared.pets.map(\.slug)
        }
    }

    private var chosen: String? { route.pet.flatMap { pets.contains($0) ? $0 : nil } ?? pets.first }
}

private struct PetForm: View {
    let pet: InstalledPet
    let controller: PetAgentsController?
    @State private var provider: AgentProvider?
    @State private var access: AgentAccess = .ask
    @State private var model = ""
    @State private var folder: URL?
    @State private var home: PlacementMode = .notch
    @State private var height: CGFloat = PetLibrary.defaultDisplayHeight
    @State private var walks = true
    @State private var speed: WalkSpeed = .normal
    @State private var isAskingFull = false
    @State private var isRemoving = false

    private var resolved: AgentProvider { provider ?? AgentProvider.current }

    var body: some View {
        Form {
            Section {
                Picker("Agent", selection: $provider) {
                    Text("App default (\(AgentProvider.current.displayName))").tag(AgentProvider?.none)
                    Divider()
                    ForEach(AgentProvider.selectableCases, id: \.self) { Text($0.displayName).tag(AgentProvider?.some($0)) }
                }
                LabeledContent("Works in") {
                    HStack {
                        Text(folder?.path.replacingOccurrences(of: NSHomeDirectory(), with: "~") ?? "~")
                            .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                        Button("Choose…", action: chooseFolder)
                        if folder != nil { Button("Reset") { folder = nil } }
                    }
                }
                TextField("Model", text: $model, prompt: Text("The agent's default"))
                    .onSubmit(saveModel)
            } header: { Text("Work") }

            Section {
                Picker("Permission", selection: Binding(get: { access }, set: { choose($0) })) {
                    ForEach(AgentAccess.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(access.explanation(for: resolved)).font(.callout).foregroundStyle(.secondary)
            } header: { Text("Access") }

            Section {
                Picker("Lives", selection: $home) {
                    Text("In the notch").tag(PlacementMode.notch)
                    Divider()
                    Text("On the desktop, along the Dock").tag(PlacementMode.dock)
                    Text("On the desktop, free to roam").tag(PlacementMode.freeRoam)
                    Text("On the desktop, left edge").tag(PlacementMode.leftStack)
                    Text("On the desktop, right edge").tag(PlacementMode.rightStack)
                }
                if home != .notch {
                    Picker("Size", selection: $height) {
                        ForEach(Array(zip(PetLibrary.displayHeightPresets, ["Tiny", "Small", "Medium", "Large", "Extra large", "Huge"])), id: \.0) {
                            Text($1).tag($0)
                        }
                    }
                    Toggle("Walks about", isOn: $walks)
                    if walks {
                        Picker("Pace", selection: $speed) {
                            ForEach(WalkSpeed.allCases, id: \.self) { Text($0.displayName).tag($0) }
                        }
                    }
                }
            } header: { Text("Home") }

            Section {
                Button("Remove \(pet.displayName)…", role: .destructive) { isRemoving = true }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: load)
        .onDisappear(perform: saveModel)
        .onChange(of: provider) {
            guard provider != pet.providerOverride else { return }
            pet.providerOverride = provider
            controller?.providerChanged(slug: pet.slug)
        }
        .onChange(of: folder) {
            guard folder != pet.workingDirectory else { return }
            pet.workingDirectory = folder
            PetConversation.of(pet.slug).restart()
        }
        .onChange(of: home) { controller?.move(slug: pet.slug, to: home) }
        .onChange(of: height) {
            guard height != Self.nearestPreset(to: PetLibrary.displayHeight(for: pet.slug)) else { return }
            PetLibrary.setDisplayHeight(height, for: pet.slug)
            controller?.applyLayoutPreferences()
        }
        .onChange(of: walks) {
            guard walks != (PetLibrary.resolvedMovementMode(for: pet.slug) != .stationary) else { return }
            PetLibrary.setMovementMode(walks ? .spriteDriven : .stationary, for: pet.slug)
        }
        .onChange(of: speed) {
            guard speed != PetLibrary.resolvedWalkSpeed(for: pet.slug) else { return }
            PetLibrary.setWalkSpeed(speed, for: pet.slug)
        }
        .alert("Let \(pet.displayName) do anything without asking?", isPresented: $isAskingFull) {
            Button("Allow full access", role: .destructive) { apply(.full) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(resolved.displayName) will be able to run any command and change or delete any file you can, in every folder, without checking with you first.")
        }
        .alert("Remove \(pet.displayName)?", isPresented: $isRemoving) {
            Button("Remove", role: .destructive) {
                controller?.despawn(slug: pet.slug)
                PetConversation.end(pet.slug)
                PetLibrary.uninstall(slug: pet.slug)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes the pet's folder and settings from this Mac. You can add it again from the gallery.")
        }
    }

    private func load() {
        provider = pet.providerOverride
        access = PetLibrary.access(for: pet.slug)
        model = pet.model ?? ""
        folder = pet.workingDirectory
        home = pet.isSpawned ? pet.placement : .notch
        height = Self.nearestPreset(to: PetLibrary.displayHeight(for: pet.slug))
        walks = PetLibrary.resolvedMovementMode(for: pet.slug) != .stationary
        speed = PetLibrary.resolvedWalkSpeed(for: pet.slug)
    }

    private static func nearestPreset(to height: CGFloat) -> CGFloat {
        PetLibrary.displayHeightPresets.min { abs($0 - height) < abs($1 - height) } ?? height
    }

    private func choose(_ new: AgentAccess) {
        if new == .full, access != .full { isAskingFull = true } else { apply(new) }
    }

    private func apply(_ new: AgentAccess) {
        guard new != access else { return }
        access = new
        PetLibrary.setAccess(new, for: pet.slug)
        PetConversation.of(pet.slug).restart()
    }

    private func saveModel() {
        let value = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value != (pet.model ?? "") else { return }
        pet.model = value.isEmpty ? nil : value
        PetConversation.of(pet.slug).restart()
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = "Use Folder"
        panel.message = "Choose the folder \(pet.displayName) works in"
        panel.directoryURL = folder ?? FileManager.default.homeDirectoryForCurrentUser
        if panel.runModal() == .OK { folder = panel.url }
    }
}

// MARK: - Agents

private struct AgentSettings: View {
    let controller: PetAgentsController?
    private let check = AgentCheck.shared
    @State private var standard = AgentProvider.current
    @State private var watches = NotchSettings.watchesSessions
    @State private var answers = NotchSettings.answersSessions
    @State private var isChanging = false
    @State private var problem: String?

    /// Only shown as on once Claude Code has really taken the plugin.
    private func setAnswers(_ isOn: Bool) {
        (isChanging, problem) = (true, nil)
        Task { @MainActor in
            problem = await ClaudePlugin.set(isOn)
            if problem == nil { answers = isOn; NotchSettings.answersSessions = isOn }
            isChanging = false
        }
    }

    var body: some View {
        Form {
            Section {
                ForEach(AgentProvider.selectableCases, id: \.self) { AgentRow(provider: $0, state: check.state($0)) }
            } footer: {
                Text("Your pets use the command line tools already on this Mac, signed in as you. This app never sees your passwords or keys.")
            }
            Section {
                Picker("Default agent", selection: $standard) {
                    ForEach(AgentProvider.selectableCases, id: \.self) { Text($0.displayName).tag($0) }
                }
            } footer: { Text("Any pet can be given a different agent on the Pets page.") }
            Section {
                Toggle("Show Claude sessions from other apps", isOn: $watches)
                Toggle(isOn: Binding(get: { answers }, set: setAnswers)) {
                    Text("Answer them from the notch")
                    Text(problem ?? (isChanging ? "Asking Claude Code…" : "Adds a small plugin to Claude Code. Turning this off removes it."))
                }
                .disabled(!watches || isChanging)
            } header: { Text("Started elsewhere") } footer: {
                Text("A session in your terminal, editor or the Claude app gets a pet while it works. Its questions still appear there too, and the first answer counts. Sessions already open pick up the plugin when they restart.")
            }
            Button("Check again") { check.run() }
        }
        .formStyle(.grouped)
        .onChange(of: standard) { AgentProvider.current = standard; controller?.defaultProviderChanged() }
        .onChange(of: watches) { NotchSettings.watchesSessions = watches }
    }
}

struct AgentRow: View {
    let provider: AgentProvider
    let state: AgentCheck.State
    @State private var hasCopied = false

    var body: some View {
        HStack(spacing: 12) {
            Sigil(provider: provider, tint: state.isUsable ? PetStatus.done.color : NotchTheme.muted, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(provider.displayName).fontWeight(.medium)
                Text(line).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            switch state {
            case .checking: ProgressView().controlSize(.small)
            case .missing:
                Button(hasCopied ? "Copied" : "Copy install command") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(provider.installCommand, forType: .string)
                    hasCopied = true
                }
            case .found(_, let signedIn):
                if signedIn != true { Button("Sign in…") { SignIn.start(provider) } }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var line: String {
        switch state {
        case .checking: return "Checking…"
        case .missing: return "Not installed"
        case .found(let version, let signedIn):
            let v = version.isEmpty ? "Installed" : "Version \(version)"
            switch signedIn {
            case .some(true):  return "\(v) · signed in"
            case .some(false): return "\(v) · not signed in"
            case .none:        return v
            }
        }
    }
}

// MARK: - About

private struct AboutSettings: View {
    private var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }

    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
            VStack(spacing: 4) {
                Text("Mini Pet Agents").font(.title2.weight(.semibold))
                Text("Version \(version)").foregroundStyle(.secondary)
            }
            Text("Your coding agents, as pets that live in the notch. Free and open source. No account, no tracking: conversations stay between this Mac and the agent you chose.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 380)
            HStack {
                Link("Source code", destination: URL(string: "https://github.com/Dev-Muhammad-Junaid/MiniPetAgents")!)
                Text("·").foregroundStyle(.tertiary)
                Link("Report a problem", destination: URL(string: "https://github.com/Dev-Muhammad-Junaid/MiniPetAgents/issues")!)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

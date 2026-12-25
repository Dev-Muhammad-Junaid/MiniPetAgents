import AppKit
import SwiftUI

/// "Add a Pet": the five that were made for this app, and a search through
/// everybody else's.
final class AddPetWindowController: NSObject, NSWindowDelegate {
    static let shared = AddPetWindowController()
    weak var controller: PetAgentsController?
    private var window: NSWindow?

    func show() {
        if window == nil {
            let made = Self.window(for: AddPetView(open: { [weak self] in self?.open($0) }, close: { [weak self] in self?.window?.close() }))
            made.delegate = self
            made.center()
            window = made
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    static func window(for view: AddPetView) -> NSWindow {
        let made = NSWindow(contentViewController: NSHostingController(rootView: view))
        made.title = "Add a Pet"
        made.titleVisibility = .hidden
        made.titlebarAppearsTransparent = true
        made.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        made.setContentSize(NSSize(width: 820, height: 580))
        made.contentMinSize = NSSize(width: 820, height: 480)
        made.contentMaxSize = NSSize(width: 820, height: 2_000)
        made.isReleasedWhenClosed = false
        made.isMovableByWindowBackground = true
        made.appearance = NSAppearance(named: .darkAqua)
        made.backgroundColor = .black
        return made
    }

    private func open(_ slug: String) {
        window?.close()
        let isOut = controller?.characters.contains { $0.petSlug == slug && $0.placement != .notch } == true
        if isOut { controller?.openChat(slug: slug) } else { controller?.notch?.open(pet: slug, mode: .pets) }
    }

    func windowWillClose(_ notification: Notification) {
        // The next visit starts from the beginning. Not during the close itself:
        // the window is still in use until it returns.
        DispatchQueue.main.async { [self] in
            window = nil
            Petdex.shared.forgetPreviews()
        }
    }
}

struct AddPetView: View {
    var open: (String) -> Void = { _ in }
    var close: () -> Void = {}
    @State var search = ""
    @State private var petdex = Petdex.shared
    @State private var found: [PetdexPet]?
    @State private var most = page
    @State private var here = Set(PetLibrary.shared.pets.map(\.slug))
    @FocusState private var isTyping: Bool

    private static let page = 10
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 5)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Add a pet").font(.system(size: 26, weight: .bold)).tracking(-0.4)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                field
            }
            .padding(.horizontal, 28).padding(.top, 42).padding(.bottom, 14)
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    if search.isEmpty {
                        originals
                        invitation
                    } else {
                        results
                    }
                }
                .padding(.horizontal, 28).padding(.top, 4).padding(.bottom, 28)
            }
        }
        .frame(width: 820)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(NotchTheme.ground)
        .foregroundStyle(NotchTheme.ink)
        .ignoresSafeArea()
        .onExitCommand { if search.isEmpty { close() } else { search = "" } }
        .onReceive(NotificationCenter.default.publisher(for: PetLibrary.didChange)) { _ in
            here = Set(PetLibrary.shared.pets.map(\.slug))
        }
        .task(id: search) { await look() }
    }

    /// Runs again for every letter. Waiting a moment first means that only the
    /// last one of a quick word is looked up.
    private func look() async {
        guard !search.isEmpty else { found = nil; most = Self.page; return }
        try? await Task.sleep(for: .milliseconds(found == nil ? 0 : 160))
        guard !Task.isCancelled else { return }
        await petdex.ask()
        let text = search, pets = petdex.pets
        let matches = await Task.detached(priority: .userInitiated) { Petdex.search(text, in: pets) }.value
        guard !Task.isCancelled else { return }
        withAnimation(.spring(duration: 0.35, bounce: 0.12)) { found = matches; most = Self.page }
    }

    // MARK: Pieces

    private var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 12.5, weight: .medium)).foregroundStyle(NotchTheme.muted)
            TextField("", text: $search, prompt: Text("Search petdex").foregroundStyle(NotchTheme.muted))
                .textFieldStyle(.plain).font(.system(size: 13)).focused($isTyping)
                .accessibilityLabel("Search petdex")
            if !search.isEmpty {
                Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(NotchTheme.muted) }
                    .buttonStyle(.plain).accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 12)
        .frame(width: 240, height: 34)
        .background(Capsule(style: .circular).fill(NotchTheme.track))
        .overlay(Capsule(style: .circular).strokeBorder(isTyping ? NotchTheme.muted : NotchTheme.hairline, lineWidth: 1))
    }

    private func heading(_ title: String, _ detail: String, @ViewBuilder end: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Text(detail).font(.system(size: 12.5)).foregroundStyle(NotchTheme.muted)
            Spacer()
            end()
        }
        .frame(height: 30)
    }

    private var originals: some View {
        let missing = Welcome.starters.filter { !here.contains($0) }
        return VStack(alignment: .leading, spacing: 10) {
            heading("The originals", "made for this app") {
                if missing.count > 1 { Button("Add all") { Welcome.install(missing) }.buttonStyle(PillButtonStyle()) }
            }
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(Welcome.starters, id: \.self) { slug in
                    let about = Welcome.about(slug)
                    PetTile(sprite: slug, name: about.name, line: about.line, lines: 3, isHere: here.contains(slug),
                            add: { Welcome.install([slug]) }, open: { open(slug) })
                }
            }
        }
    }

    private var invitation: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading("From petdex", "thousands more, shared by other people") { site }
            HStack(spacing: 8) {
                Text("Search by name, or try").font(.system(size: 13)).foregroundStyle(NotchTheme.inkSoft).padding(.trailing, 4)
                ForEach(["cat", "robot", "ghost", "dragon", "panda"], id: \.self) { word in
                    Button(word) { search = word }.buttonStyle(PillButtonStyle())
                }
                Spacer()
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(NotchTheme.card))
            Text("A pet is only pictures. Nothing that comes with it is run.")
                .font(.system(size: 11.5)).foregroundStyle(NotchTheme.muted)
        }
    }

    private var site: some View {
        Link(destination: URL(string: "https://petdex.dev")!) {
            Text("petdex.dev \(Text(Image(systemName: "arrow.up.right")).font(.system(size: 9, weight: .bold)))")
                .font(.system(size: 12.5, weight: .medium)).foregroundStyle(NotchTheme.inkSoft)
        }
    }

    @ViewBuilder private var results: some View {
        if petdex.stage == .failed {
            message("petdex can't be reached right now.") { Button("Try again") { Task { await look() } }.buttonStyle(PillButtonStyle()) }
        } else if petdex.stage != .ready {
            message("Asking petdex…") { ProgressView().controlSize(.small) }
        } else if let found {
            if found.isEmpty {
                message("No pet is called “\(search)”.") { site }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    heading(found.count == 1 ? "1 pet" : "\(found.count.formatted()) pets", "on petdex, shared by other people") { site }
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(found.prefix(most)) { pet in
                            PetdexTile(pet: pet, isHere: here.contains(pet.slug), open: { open(pet.slug) })
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    if found.count > most {
                        Button("Show more") { withAnimation(.spring(duration: 0.35, bounce: 0.12)) { most += Self.page } }
                            .buttonStyle(PillButtonStyle()).frame(maxWidth: .infinity).padding(.top, 8)
                    }
                }
            }
        }
    }

    private func message(_ text: String, @ViewBuilder below: () -> some View) -> some View {
        VStack(spacing: 14) {
            Text(text).font(.system(size: 14, weight: .medium)).foregroundStyle(NotchTheme.inkSoft)
            below()
        }
        .frame(maxWidth: .infinity).padding(.vertical, 120)
    }
}

/// A pet to meet. It waves while the pointer is on it, and jumps when it is added.
private struct PetTile: View {
    let sprite: String
    let name: String
    let line: String
    var lines = 1
    let isHere: Bool
    var isReady = true
    var retry: (() -> Void)?
    let add: () -> Void
    let open: () -> Void
    @State private var isHovering = false
    @State private var isPleased = false

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if isReady {
                    SpriteView(slug: sprite, state: isPleased ? .jumping : isHovering ? .waving : .idle)
                } else {
                    PetMark(size: 30).foregroundStyle(NotchTheme.hairline)
                }
            }
            .frame(height: 104)
            Text(name).font(.system(size: 14, weight: .semibold)).lineLimit(1).padding(.top, 8)
            Text(line).font(.system(size: 11.5)).foregroundStyle(NotchTheme.muted)
                .multilineTextAlignment(.center).lineLimit(lines)
                .frame(height: CGFloat(lines) * 14.5, alignment: .top).padding(.top, 3)
            button.padding(.top, 12)
        }
        .padding(.horizontal, 12).padding(.top, 14).padding(.bottom, 14)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(isHovering ? NotchTheme.cardRaised : NotchTheme.card))
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .animation(.easeOut(duration: 0.15), value: isHovering)
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(name). \(line)")
    }

    @ViewBuilder private var button: some View {
        if let retry {
            Button("Try again", action: retry).buttonStyle(PillButtonStyle())
        } else if isHere {
            Button(action: open) {
                HStack(spacing: 5) {
                    if !isHovering { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(PetStatus.done.color) }
                    Text(isHovering ? "Show" : "Added")
                }
                .frame(minWidth: 52)
            }
            .buttonStyle(PillButtonStyle())
            .accessibilityLabel("Show \(name)")
        } else {
            Button {
                add()
                isPleased = true
                Task { try? await Task.sleep(for: .seconds(1.6)); isPleased = false }
            } label: { Text("Add").frame(minWidth: 52) }
            .buttonStyle(PillButtonStyle(kind: isHovering ? .primary : .quiet))
            .disabled(!isReady).opacity(isReady ? 1 : 0.4)
            .accessibilityLabel("Add \(name)")
        }
    }
}

/// The same for somebody else's pet, which has to be fetched to be seen.
private struct PetdexTile: View {
    let pet: PetdexPet
    let isHere: Bool
    let open: () -> Void
    @State private var folder: URL?
    @State private var problem: String?
    @State private var tries = 0

    var body: some View {
        PetTile(sprite: pet.preview, name: pet.name, line: problem ?? pet.maker.map { "shared by \($0)" } ?? "", isHere: isHere,
                isReady: folder != nil, retry: problem == nil ? nil : { tries += 1 },
                add: {
                    guard let folder else { return }
                    do { try PetLibrary.add(folder, as: pet.slug) } catch { problem = "Couldn’t be added" }
                    PetLibrary.shared.rescan()
                }, open: open)
            .task(id: tries) {
                problem = nil
                do { folder = try await Petdex.shared.fetch(pet) }
                catch is CancellationError {}
                catch { problem = error.localizedDescription }
            }
    }
}

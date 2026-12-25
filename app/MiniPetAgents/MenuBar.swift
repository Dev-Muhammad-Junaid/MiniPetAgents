import AppKit

/// The menu bar item: what needs you, a way into the notch, and a way out.
///
/// It is short on purpose. Anything that is a setting lives in the Settings
/// window, where there is room to explain it.
final class MenuBarController: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private weak var controller: PetAgentsController?
    private let checkForUpdates: () -> Void
    private var observer: NSObjectProtocol?

    init(controller: PetAgentsController?, checkForUpdates: @escaping () -> Void) {
        self.controller = controller
        self.checkForUpdates = checkForUpdates
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        updateIcon()
        observer = NotificationCenter.default.addObserver(
            forName: NotchCommandCentre.attentionChanged, object: nil, queue: .main) { [weak self] _ in self?.updateIcon() }
    }

    deinit { observer.map(NotificationCenter.default.removeObserver) }

    private var waiting: [(pet: InstalledPet, request: PermissionRequest)] {
        PetLibrary.shared.pets.flatMap { pet in PetConversation.of(pet.slug).pending.map { (pet, $0) } }
    }

    private func updateIcon() {
        let count = waiting.count + SessionWatcher.shared.visible().filter { $0.status == .needsYou }.count
        item.button?.image = Self.icon(needsYou: count > 0)
        item.button?.setAccessibilityLabel(count == 0 ? "Mini Pet Agents"
            : "Mini Pet Agents, \(count) pet\(count == 1 ? "" : "s") waiting for you")
    }

    // MARK: - Menu

    /// Built when it opens, so it can never show something that has changed.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        Self.fill(menu, controller: controller, waiting: waiting, checkForUpdates: checkForUpdates)
    }

    /// Separate from the status item so it can be tested without adding one.
    static func fill(_ menu: NSMenu, controller: PetAgentsController?,
                     waiting: [(pet: InstalledPet, request: PermissionRequest)] = [],
                     checkForUpdates: @escaping () -> Void = {}) {
        let notch = controller?.notch
        for ask in waiting.prefix(3) {
            menu.addItem(MenuAction(title(for: ask.request, from: ask.pet.displayName), symbol: "hand.raised.fill") {
                notch?.open(pet: ask.pet.slug, mode: .pets, showPet: true)
            })
        }
        if !waiting.isEmpty { menu.addItem(.separator()) }

        let open = MenuAction("Open the Notch", key: NotchSettings.usesShortcut ? "p" : "") { notch?.open() }
        open.keyEquivalentModifierMask = [.control, .option]
        menu.addItem(open)
        let pets = PetLibrary.shared.pets
        let everyone = MenuAction("Message Every Pet…") { BroadcastComposerController.shared.show() }
        everyone.isEnabled = pets.count > 1
        menu.addItem(everyone)

        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "Pets"))
        for pet in pets { menu.addItem(row(for: pet, controller: controller)) }
        menu.addItem(MenuAction("Add a Pet…", symbol: "plus") { AddPetWindowController.shared.show() })

        menu.addItem(.separator())
        menu.addItem(MenuAction("Settings…", key: ",") { SettingsWindowController.shared.show() })
        menu.addItem(MenuAction("Check for Updates…", run: checkForUpdates))
        menu.addItem(.separator())
        menu.addItem(MenuAction("Quit Mini Pet Agents", key: "q") { NSApp.terminate(nil) })
    }

    private static func title(for request: PermissionRequest, from name: String) -> String {
        switch request.kind {
        case .tool:      return "\(name) needs your OK"
        case .plan:      return "\(name) has a plan"
        case .questions: return "\(name) has a question"
        }
    }

    private static func row(for pet: InstalledPet, controller: PetAgentsController?) -> NSMenuItem {
        let slug = pet.slug
        let talk = PetConversation.of(slug)
        let provider = (pet.providerOverride ?? AgentProvider.current).displayName
        let isOut = controller?.characters.contains { $0.petSlug == slug } ?? false

        let row = NSMenuItem(title: pet.displayName, action: nil, keyEquivalent: "")
        if #available(macOS 14.4, *) {
            row.subtitle = provider + (talk.status == .idle ? "" : " · \(talk.status.label.lowercased())")
        }
        let sub = NSMenu()
        sub.autoenablesItems = false
        sub.addItem(MenuAction("Open Chat") { controller?.openChat(slug: slug) })
        sub.addItem(MenuAction("New Chat") { talk.startNew(); controller?.openChat(slug: slug) })
        if talk.status == .working { sub.addItem(MenuAction("Stop") { talk.stop() }) }
        sub.addItem(.separator())
        let inside = MenuAction("In the Notch") { controller?.move(slug: slug, to: .notch) }
        inside.state = isOut ? .off : .on
        sub.addItem(inside)
        let outside = MenuAction("On the Desktop") {
            // Back to where it last stood out there.
            controller?.move(slug: slug, to: pet.placement == .notch ? .dock : pet.placement)
        }
        outside.state = isOut ? .on : .off
        sub.addItem(outside)
        sub.addItem(.separator())
        sub.addItem(MenuAction("\(pet.displayName) Settings…") { SettingsWindowController.shared.show(.pets, pet: slug) })
        row.submenu = sub
        return row
    }

    // MARK: - Icon

    /// The app's mark, with a dot when a pet needs you.
    static func icon(needsYou: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            context.scaleBy(x: 0.75, y: 0.75)
            context.addPath(AppMark.path)
            context.setFillColor(NSColor.labelColor.cgColor)
            context.fillPath()
            context.restoreGState()
            guard needsYou else { return true }
            context.setBlendMode(.clear)
            context.fillEllipse(in: CGRect(x: 11.9, y: -0.6, width: 6.7, height: 6.7))
            context.setBlendMode(.normal)
            context.setFillColor(NSColor(hex: PetStatus.needsYou.hex).cgColor)
            context.fillEllipse(in: CGRect(x: 13, y: 0.5, width: 4.5, height: 4.5))
            return true
        }
        // A template follows the menu bar's own colour. The dot has a colour of
        // its own, so that version resolves the label colour as it is drawn.
        image.isTemplate = !needsYou
        return image
    }
}

/// A menu item that runs a closure.
final class MenuAction: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, key: String = "", symbol: String? = nil, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
        image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
    }

    @available(*, unavailable) required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() { run() }
}

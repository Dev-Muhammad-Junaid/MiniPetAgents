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
        menu.addItem(MenuAction("Add a Pet…", symbol: "plus") { PetGalleryWindowController.shared.show() })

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

    /// The app's mark: Iris, the cat on the icon, as one flat shape. The eyes
    /// are holes, because the menu bar only looks at how opaque an image is and
    /// painted eyes would disappear.
    static func icon(needsYou: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.labelColor.set()
            NSBezierPath(ovalIn: NSRect(x: 1.2, y: 1.6, width: 15.6, height: 12.2)).fill()
            for side in [-1.0, 1.0] {
                let ear = NSBezierPath()
                ear.move(to: NSPoint(x: 9 + side * 6.75, y: 8.6))
                ear.line(to: NSPoint(x: 9 + side * 6.1, y: 15.4))
                ear.line(to: NSPoint(x: 9 + side * 1.9, y: 12.4))
                ear.close()
                ear.lineJoinStyle = .round
                ear.lineWidth = 1.6
                ear.fill()
                ear.stroke()
            }
            let context = NSGraphicsContext.current
            context?.compositingOperation = .destinationOut
            for x in [5.3, 10.6] { NSBezierPath(ovalIn: NSRect(x: x, y: 5.4, width: 2.1, height: 4.4)).fill() }
            guard needsYou else { return true }
            NSBezierPath(ovalIn: NSRect(x: 11.6, y: -1, width: 7, height: 7)).fill()
            context?.compositingOperation = .sourceOver
            NSColor(hex: PetStatus.needsYou.hex).set()
            NSBezierPath(ovalIn: NSRect(x: 12.6, y: 0, width: 5, height: 5)).fill()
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

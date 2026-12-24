import AppKit
import RavanCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var broker: Broker!
    private var server: SocketServer!
    private var model: DrawerModel!
    private var notifier: Notifier!
    private var item: NSStatusItem!
    private let popover = NSPopover()
    private var about: NSWindow?
    private var timer: Timer?
    private var updateTimer: Timer?
    private var updates: UpdateChecker?
    private var appearance: NSKeyValueObservation?

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            try Paths.prepare()
            broker = Broker(store: try Store(path: Paths.database))
            server = SocketServer(broker: broker, path: Paths.socket)
        } catch {
            return stop(error)
        }
        model = DrawerModel(broker: broker)
        notifier = Notifier(broker: broker) { [weak self] id in self?.openDrawer(at: id) }
        broker.onChange = { [weak self] question in
            DispatchQueue.main.async {
                self?.notifier.update(question)
                self?.refresh()
            }
        }
        NSApp.mainMenu = EditMenu.make()
        StatusIcon.startNearTheClock()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = StatusIcon.positionName
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        appearance = NSApp.observe(\.effectiveAppearance, options: [.initial]) { [weak self] app, _ in
            self?.model.systemIsDark = app.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        }
        popover.behavior = .transient
        popover.hasFullSizeContent = true
        popover.delegate = self
        let drawer = NSHostingController(rootView: DrawerView(model: model))
        drawer.sizingOptions = [.preferredContentSize]
        popover.contentViewController = drawer
        refresh()
        notifier.start(waiting: model.waiting)
        do { try server.start() } catch { return stop(error) }
        timer = every(1) { [weak self] in try? self?.broker.tick() }
        startUpdateChecks()
    }

    private func every(_ seconds: Double, _ work: @escaping () -> Void) -> Timer {
        let timer = Timer(timeInterval: seconds, repeats: true) { _ in work() }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    private func startUpdateChecks() {
        guard ProcessInfo.processInfo.environment["RAVAN_HOME"] == nil, let installed = Version.installed else { return }
        let updates = UpdateChecker(installed: installed) { done in Release.latest { result in DispatchQueue.main.async { done(result) } } }
        updates.onNewRelease = { [weak self] in
            self?.notifier.announce("Ravan \($0.version) is available", "Click to see what is new and update.", id: Notifier.updateId)
        }
        notifier.openUpdate = { [weak self] in self?.updateClicked() }
        self.updates = updates
        if updates.wasJustUpdated() { notifier.announce("Ravan is updated", "You now have version \(installed).", id: "updated") }
        updates.checkIfDue()
        updateTimer = every(3600) { [weak updates] in updates?.checkIfDue() }
    }

    @objc private func updateClicked() {
        guard let updates, !updates.isUpdating else { return }
        updates.check { [weak self] result in
            switch result {
            case .success(let release?): self?.offer(release)
            case .success(nil): self?.show("Ravan is up to date", "You have version \(Version.installed?.description ?? "").")
            case .failure(let error): self?.show("Ravan cannot check for updates", (error as? WireError)?.description ?? error.localizedDescription)
            }
        }
    }

    private func offer(_ release: Release) {
        let notes = release.notes.isEmpty ? "" : release.notes + "\n\n"
        guard show("Update to Ravan \(release.version)?", notes + "Ravan builds the new version on this Mac and then restarts. Waiting questions are kept.", buttons: ["Update", "Later"]) else { return }
        updates?.isUpdating = true
        DispatchQueue.global().async { [weak self] in
            let result = Result { try Updater().install(release.version) }
            DispatchQueue.main.async {
                self?.updates?.isUpdating = false
                if case .failure(let error) = result { self?.show("The update did not work", "You still have the old version.\n\n\(error)") }
            }
        }
    }

    @discardableResult
    private func show(_ title: String, _ text: String, buttons: [String] = ["OK"]) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        buttons.forEach { alert.addButton(withTitle: $0) }
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    func applicationWillTerminate(_ notification: Notification) { server?.stop() }

    func popoverWillShow(_ notification: Notification) { notifier.checkPermission { [weak self] in self?.model.notificationsAreOff = !$0 } }

    func popoverDidClose(_ notification: Notification) { item.length = NSStatusItem.variableLength }

    private func stop(_ error: Error) {
        show("Ravan cannot start", "\(error)")
        exit(0)
    }

    private func refresh() {
        model.reload()
        let count = model.waiting.count
        item.button?.image = StatusIcon.image(waiting: count)
        item.button?.imagePosition = count == 0 ? .imageOnly : .imageLeading
        item.button?.title = countLabel(count)
        if popover.isShown { widenIcon() }
        item.button?.setAccessibilityLabel(count == 0 ? "Ravan, nothing needs you" : "Ravan, \(count) waiting")
    }

    @objc private func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            showMenu()
        } else if popover.isShown {
            popover.performClose(nil)
        } else {
            openDrawer(at: nil)
        }
    }

    private func openDrawer(at id: Int?) {
        model.open(at: id)
        showDrawer()
    }

    @objc private func openHistory() {
        model.show(history: true)
        DispatchQueue.main.async { self.showDrawer() }
    }

    private func showDrawer() {
        guard let button = item.button else { return }
        if !popover.isShown { item.length = button.intrinsicContentSize.width }
        popover.appearance = Theme.of(model.look).appearance
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        pointArrow()
    }

    private func pointArrow() {
        guard let icon = item.button?.window?.frame, let view = popover.contentViewController?.view, let drawer = view.window?.frame else { return }
        model.arrowX = icon.midX - drawer.minX - view.safeAreaInsets.left
    }

    private func widenIcon() {
        guard let button = item.button, button.intrinsicContentSize.width > item.length else { return }
        item.length = button.intrinsicContentSize.width
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self, popover] in
            guard popover.isShown else { return }
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            self?.pointArrow()
        }
    }

    private func showMenu() {
        let menu = NSMenu()
        menu.addItem(withTitle: "History", action: #selector(openHistory), keyEquivalent: "").target = self
        let styles = NSMenu()
        for style in DrawerStyle.allCases {
            let choice = styles.addItem(withTitle: style.title, action: #selector(chooseStyle), keyEquivalent: "")
            choice.target = self
            choice.representedObject = style.rawValue
            choice.state = style == model.style ? .on : .off
        }
        menu.addItem(withTitle: "Appearance", action: nil, keyEquivalent: "").submenu = styles
        menu.addItem(.separator())
        menu.addItem(withTitle: "About Ravan", action: #selector(showAbout), keyEquivalent: "").target = self
        if let updates {
            let update = menu.addItem(withTitle: updates.menuTitle, action: updates.isUpdating ? nil : #selector(updateClicked), keyEquivalent: "")
            update.target = self
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Ravan", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    @objc private func chooseStyle(_ sender: NSMenuItem) {
        guard let style = (sender.representedObject as? String).flatMap(DrawerStyle.init) else { return }
        model.style = style
        DispatchQueue.main.async { self.openDrawer(at: nil) }
    }

    @objc private func showAbout() {
        if about == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: AboutView(model: model)))
            window.styleMask = [.titled, .closable]
            window.title = "About Ravan"
            window.isReleasedWhenClosed = false
            window.center()
            about = window
        }
        NSApp.activate(ignoringOtherApps: true)
        about?.makeKeyAndOrderFront(nil)
    }
}

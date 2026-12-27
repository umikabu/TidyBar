import AppKit
import Combine
import TidyCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = AppModel.shared
    private var statusItem: NSStatusItem!
    private var spacers: [NSStatusItem] = []
    private var panel: PanelController!
    private var appearance: AppearanceController!
    private var hotKeys: HotKeys!
    private var barEvents: BarEvents!
    private var signals: [DispatchSourceSignal] = []
    private var cancellables: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let me = NSRunningApplication.current
        let twins = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
        if twins.contains(where: { $0.processIdentifier != me.processIdentifier }) {
            exit(0)
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.autosaveName = "TidyBar.Main"
        statusItem.button?.target = self
        statusItem.button?.action = #selector(clicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])

        panel = PanelController(model: model)
        panel.anchor = { [weak self] in self?.statusItem.button?.window?.frame }
        panel.onVisibilityChange = { [weak self] _ in self?.updateIcon() }
        appearance = AppearanceController(model: model)
        hotKeys = HotKeys()
        barEvents = BarEvents(model: model, panel: panel, reveal: { [weak self] in self?.toggleHidden(show: true) })

        model.onAppearanceChange = { [weak self] in self?.updateLooks() }
        model.onHotKeysChange = { [weak self] in self?.updateHotKeys() }
        model.$reveal.combineLatest(model.$isPaused, model.$status).receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateIcon() }.store(in: &cancellables)

        // `kill` and system shutdown reach us as signals: put the icons back first.
        for number in [SIGTERM, SIGINT, SIGHUP] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signals.append(source)
        }

        model.start(paused: NSEvent.modifierFlags.contains(.option))
        updateLooks()
        updateHotKeys()
        if model.status != .ready || !UserDefaults.standard.bool(forKey: "didSetup") { WelcomeWindow.show() }
        #if TIDYBAR_TOOLS
        Bench.runIfAsked(model)
        #endif
    }

    func applicationWillTerminate(_ notification: Notification) { model.stop() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        model.status == .ready ? SettingsWindow.show() : WelcomeWindow.show()
        return false
    }

    // MARK: - Status item

    private func updateLooks() {
        updateIcon()
        appearance.update()
        barEvents.update()
        guard spacers.map({ Double($0.length) }) != model.config.spacers else { return }
        spacers.forEach(NSStatusBar.system.removeStatusItem)
        spacers = model.config.spacers.enumerated().map { index, width in
            let item = NSStatusBar.system.statusItem(withLength: width)
            item.autosaveName = "TidyBar.Spacer.\(index)"
            item.button?.setAccessibilityLabel(L("Boşluk"))
            return item
        }
    }

    private func updateIcon() {
        let isOpen = panel.isOpen || model.reveal != .none
        let base = model.config.symbol
        let name = model.status != .ready ? "exclamationmark.triangle" : isOpen ? base + ".fill" : base
        let image =
            NSImage(systemSymbolName: name, accessibilityDescription: "TidyBar")
            ?? NSImage(systemSymbolName: base, accessibilityDescription: "TidyBar")
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.appearsDisabled = model.isPaused
        statusItem.button?.toolTip = model.isPaused ? L("TidyBar duraklatıldı") : "TidyBar"
    }

    @objc private func clicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showMenu()
        } else if event?.modifierFlags.contains(.option) == true {
            toggleAlwaysHidden()
        } else {
            toggleHidden()
        }
    }

    private func showMenu() {
        panel.close()
        let menu = NSMenu()
        menu.addItem(item(L("Ara…"), #selector(search)))
        menu.addItem(item(L("Her Zaman Gizli Olanları Göster"), #selector(toggleAlwaysHidden)))
        if model.config.profiles.count > 1 {
            let profiles = NSMenu()
            for profile in model.config.profiles {
                let entry = item(profile.name, #selector(pickProfile))
                entry.representedObject = profile.id
                entry.state = profile.id == model.layout.id ? .on : .off
                profiles.addItem(entry)
            }
            let parent = NSMenuItem(title: L("Profil"), action: nil, keyEquivalent: "")
            parent.submenu = profiles
            menu.addItem(parent)
        }
        menu.addItem(.separator())
        let pause = item(L("Tüm Simgeleri Göster (Duraklat)"), #selector(togglePause))
        pause.state = model.isPaused ? .on : .off
        menu.addItem(pause)
        menu.addItem(item(L("Ayarlar…"), #selector(openSettings)))
        menu.addItem(.separator())
        menu.addItem(item(L("TidyBar'dan Çık"), #selector(quit)))
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    // MARK: - Actions

    private func toggleHidden(show: Bool = false) {
        switch model.config.revealStyle {
        case .panel:
            if show { if !panel.isOpen { panel.open(byHover: true) } } else { panel.toggle(all: false) }
        case .menuBar:
            model.setReveal(show || model.reveal == .none ? .hidden : .none)
        }
    }

    @objc private func toggleAlwaysHidden() {
        switch model.config.revealStyle {
        case .panel: panel.toggle(all: true)
        case .menuBar: model.setReveal(model.reveal == .all ? .none : .all)
        }
    }

    @objc private func search() { panel.open(search: true) }
    @objc private func openSettings() { SettingsWindow.show() }
    @objc private func togglePause() { model.isPaused.toggle() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func pickProfile(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { model.config.activeProfileID = id }
    }

    private func updateHotKeys() {
        var keys: [(KeyCombo, () -> Void)] = []
        for (name, combo) in model.config.hotKeys {
            guard let action = HotKeyAction(rawValue: name) else { continue }
            keys.append((combo, { [weak self] in self?.perform(action) }))
        }
        for (id, combo) in model.config.appHotKeys {
            keys.append((combo, { [weak self] in self?.model.open(id) }))
        }
        hotKeys.set(keys)
    }

    private func perform(_ action: HotKeyAction) {
        switch action {
        case .toggleHidden: toggleHidden()
        case .toggleAlwaysHidden: toggleAlwaysHidden()
        case .search: panel.isOpen ? panel.close() : search()
        case .nextProfile: model.nextProfile()
        case .toggleAutoRehide: model.config.rehide = model.config.rehide == .never ? .timer : .never
        }
    }
}

/// Hover, empty click and scroll in the menu bar. Monitors exist only for enabled options.
@MainActor
final class BarEvents {
    private let model: AppModel
    private let panel: PanelController
    private let reveal: () -> Void
    private var monitors: [Any] = []
    private var hover: DispatchWorkItem?
    private var leave: DispatchWorkItem?

    init(model: AppModel, panel: PanelController, reveal: @escaping () -> Void) {
        self.model = model
        self.panel = panel
        self.reveal = reveal
    }

    func update() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        let config = model.config
        var mask: NSEvent.EventTypeMask = []
        if config.showOnHover { mask.insert(.mouseMoved) }
        if config.showOnEmptyClick { mask.insert(.leftMouseDown) }
        if config.showOnScroll { mask.insert(.scrollWheel) }
        guard !mask.isEmpty else { return }
        let handler: (NSEvent) -> Void = { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: handler) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { handler($0); return $0 }) {
            monitors.append(local)
        }
    }

    private func isInMenuBar(_ point: NSPoint) -> Bool {
        NSScreen.screens.contains { $0.frame.contains(point) && point.y >= $0.visibleFrame.maxY }
    }

    private func handle(_ event: NSEvent) {
        let point = NSEvent.mouseLocation
        let inBar = isInMenuBar(point)
        switch event.type {
        case .mouseMoved:
            if inBar {
                leave?.cancel()
                leave = nil
                guard hover == nil, !panel.isOpen, model.reveal == .none else { return }
                let work = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated {
                        self?.hover = nil
                        if self?.isInMenuBar(NSEvent.mouseLocation) == true { self?.ifEmpty { self?.reveal() } }
                    }
                }
                hover = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
            } else {
                hover?.cancel()
                hover = nil
                guard panel.isOpen, panel.openedByHover, leave == nil,
                    panel.frame?.insetBy(dx: -12, dy: -12).contains(point) == false
                else { return }
                let work = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated {
                        self?.leave = nil
                        guard let self, self.panel.frame?.contains(NSEvent.mouseLocation) == false,
                            self.model.openingApp == nil
                        else { return }
                        self.panel.close()
                    }
                }
                leave = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
            }
        case .leftMouseDown where inBar:
            ifEmpty { [weak self] in self?.reveal() }
        case .scrollWheel where inBar && abs(event.scrollingDeltaY) + abs(event.scrollingDeltaX) > 3:
            if !panel.isOpen, model.reveal == .none { reveal() }
        default: break
        }
    }

    /// Runs `action` if nothing clickable is under the pointer. Needs Accessibility.
    private func ifEmpty(_ action: @escaping @MainActor () -> Void) {
        guard Trust.isTrusted, let main = NSScreen.screens.first else { return }
        let mouse = NSEvent.mouseLocation
        let point = CGPoint(x: mouse.x, y: main.frame.maxY - mouse.y)
        StatusItems.queue.async {
            let role = StatusItems.element(at: point).flatMap { StatusItems.string($0, kAXRoleAttribute) }
            let busy: Set<String> = [
                kAXMenuBarItemRole, kAXMenuItemRole, kAXMenuRole, kAXButtonRole, kAXImageRole, kAXStaticTextRole,
                "AXMenuExtra", kAXPopUpButtonRole,
            ]
            if role == nil || busy.contains(role!) { return }
            DispatchQueue.main.async(execute: action)
        }
    }
}

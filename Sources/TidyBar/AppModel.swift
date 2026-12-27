import AppKit
import Combine
import IOKit.ps
import OSLog
import ServiceManagement
import TidyCore

let log = Logger(subsystem: "com.umikabu.TidyBar", category: "app")

struct AppRow: Identifiable, Equatable {
    let id: String
    let name: String
    let isRunning: Bool
}

@MainActor
final class AppModel: ObservableObject {
    enum Reveal: Int { case none, hidden, all }

    static let shared = AppModel()

    @Published var config: Config { didSet { configChanged(from: oldValue) } }
    @Published private(set) var apps: [AppRow] = []
    @Published private(set) var status: SwitchEngine.Status = .noList
    @Published private(set) var isTrusted = Trust.isTrusted
    /// Sections shown in the menu bar itself for now.
    @Published private(set) var reveal: Reveal = .none
    /// Everything stays visible until the user resumes (Option held at launch).
    @Published var isPaused = false { didSet { if isPaused != oldValue { apply() } } }
    @Published private(set) var ruleProfileID: UUID?
    @Published private(set) var openingApp: String?
    @Published private(set) var unlisted: Set<String> = []

    let engine = SwitchEngine(
        store: SystemListStore(), defaults: .standard, ownBundleID: Bundle.main.bundleIdentifier ?? "")
    var onAppearanceChange: () -> Void = {}
    var onHotKeysChange: () -> Void = {}
    var onOpened: () -> Void = {}

    private var lent: Set<String> = []
    private var lastSettingsUse = Date.distantPast
    private var watcher: DispatchSourceFileSystemObject?
    private var runningAppsObserver: NSKeyValueObservation?
    private var pendingApply: DispatchWorkItem?
    private var rehideTimer: Timer?
    private var ruleTimer: Timer?
    private var isPoweringOff = false
    private var icons: [String: NSImage] = [:]
    private var names: [String: String] = [:]

    private init() {
        config = Config.decode(UserDefaults.standard.data(forKey: "config"))
    }

    #if TIDYBAR_TOOLS
    /// A model with example settings for `Snapshots`; it never touches the real list or settings.
    static func sample(status: SwitchEngine.Status = .ready) -> AppModel {
        let model = AppModel()
        model.isSample = true
        var config = Config()
        // Well-known menu bar apps, the same on every Mac, whatever is really running here.
        let sections: [(String, String, Section)] = [
            ("com.umikabu.aistatsbar", "AIStatsBar", .visible), ("com.google.drivefs", "Google Drive", .visible),
            ("eu.exelban.Stats", "Stats", .visible), ("com.if.Amphetamine", "Amphetamine", .visible),
            ("com.sindresorhus.Command-X", "Command X", .hidden), ("com.ethanbills.DockDoor", "DockDoor", .hidden),
            ("me.damir.dropover-mac", "Dropover", .hidden), ("org.p0deje.Maccy", "Maccy", .hidden),
            ("com.knollsoft.Rectangle", "Rectangle", .hidden), ("cc.ffitch.shottr", "Shottr", .hidden),
            ("com.anthropic.claudefordesktop", "Claude", .hidden), ("com.lujjjh.LinearMouse", "LinearMouse", .hidden),
        ]
        let ids = sections.map(\.0)
        for (id, name, section) in sections {
            config.activeProfile.move(id, to: section)
            model.names[id] = name
        }
        config.profiles.append(Profile(name: L("Sunum")))
        config.rules = [
            Rule(condition: .externalDisplay, profileID: config.profiles[1].id, isEnabled: false),
            Rule(condition: .time(start: 540, end: 1080), profileID: config.profiles[0].id),
        ]
        config.lightStyle.fill = .gradient
        config.spacers = [16]
        config.hotKeys["search"] = KeyCombo(keyCode: 49, modifiers: 0, label: "⌥⌘" + L("key.space"))
        model.config = config
        model.apps = ids.map { AppRow(id: $0, name: model.name($0), isRunning: true) }
        model.status = status
        model.isTrusted = status == .ready
        return model
    }
    #endif

    private var isSample = false

    // MARK: - Lifecycle

    func start(paused: Bool) {
        ListFileAccess.restore()
        isPaused = paused
        let center = NSWorkspace.shared.notificationCenter
        // NSWorkspace posts no launch notification for menu bar only apps; this list has them all.
        runningAppsObserver = NSWorkspace.shared.observe(\.runningApplications, options: [.new, .old]) {
            [weak self] _, change in
            let launched = change.kind != .removal && !(change.newValue ?? []).isEmpty
            DispatchQueue.main.async { self?.appsChanged(launched: launched) }
        }
        center.addObserver(forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main) {
            [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let wasSettings = app?.bundleIdentifier == "com.apple.systempreferences"
            MainActor.assumeIsolated {
                if wasSettings { self?.lastSettingsUse = Date() }
                if self?.config.rehide == .focusChange { self?.setReveal(.none) }
            }
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.applySoon(after: 2) }
            }
        }
        center.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) {
            [weak self] _ in MainActor.assumeIsolated { self?.isPoweringOff = true }
        }
        DistributedNotificationCenter.default().addObserver(
            forName: .init("com.apple.accessibility.api"), object: nil, queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self?.refreshTrust() }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.evaluateRules() } }

        updateRuleTimer()
        evaluateRules()
        apply()
        watchFile()
    }

    /// Puts everything back unless the Mac is shutting down and TidyBar starts again at login:
    /// then the icons stay hidden, so they don't flash at every login.
    func stop() {
        if isPoweringOff, SMAppService.mainApp.status == .enabled { return }
        engine.restoreAll()
    }

    func refreshTrust() {
        let now = Trust.isTrusted
        if now != isTrusted { isTrusted = now }
    }

    /// Notices switches the user turned on in System Settings.
    func refreshAccess() {
        guard !isSample else { return }
        refreshTrust()
        guard status == .needsAccess || status == .noList else { return }
        apply()
        if status == .ready { watchFile() }
    }

    // MARK: - Hiding

    var layout: Profile {
        config.profiles.first { $0.id == ruleProfileID } ?? config.activeProfile
    }

    private var wantedHidden: Set<String> {
        guard !isPaused else { return [] }
        var set: Set<String>
        switch reveal {
        case .none: set = layout.hidden.union(layout.alwaysHidden)
        case .hidden: set = layout.alwaysHidden
        case .all: set = []
        }
        set.subtract(lent)
        return set
    }

    func apply() {
        pendingApply?.cancel()
        let settings =
            NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.systempreferences"
            || Date().timeIntervalSince(lastSettingsUse) < 5
        let outcome = engine.apply(hidden: wantedHidden, userIsInSettings: settings)
        if outcome.status != status { status = outcome.status }
        if outcome.unlisted != unlisted { unlisted = outcome.unlisted }
        if !outcome.released.isEmpty {
            var next = config
            for id in outcome.released { next.edit(layout.id) { $0.move(id, to: .visible) } }
            config = next
        }
        refreshApps()
    }

    private func applySoon(after delay: TimeInterval) {
        pendingApply?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.apply() } }
        pendingApply = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func appsChanged(launched: Bool) {
        evaluateRules()
        refreshApps()
        guard launched else { return }
        // macOS lists a new app only after its icon first appears.
        for delay in [1.0, 3.0, 10.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.apply() }
        }
    }

    /// cfprefsd replaces the file on every save, so the watch is set up again each time.
    private func watchFile() {
        watcher?.cancel()
        watcher = nil
        let descriptor = Darwin.open(SystemListStore.fileURL.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .extend, .delete, .rename], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.applySoon(after: 0.4)
                if !source.data.isDisjoint(with: [.delete, .rename]) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self?.watchFile() }
                }
            }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        watcher = source
    }

    // MARK: - Revealing in the menu bar

    func setReveal(_ next: Reveal) {
        rehideTimer?.invalidate()
        if next != .none, config.rehide == .timer {
            rehideTimer = .scheduledTimer(withTimeInterval: max(2, config.rehideSeconds), repeats: false) {
                [weak self] _ in MainActor.assumeIsolated { self?.setReveal(.none) }
            }
        }
        guard next != reveal else { return }
        reveal = next
        apply()
    }

    // MARK: - Apps

    private func refreshApps() {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let entries = engine.entries.filter { engine.canSwitch($0.bundleID) }
        let used = layout.hidden.union(layout.alwaysHidden)
        var rows: [String: AppRow] = [:]
        for entry in entries {
            let isRunning = running.contains(entry.bundleID) || !running.isDisjoint(with: entry.helpers)
            guard isRunning || used.contains(entry.bundleID) else { continue }
            rows[entry.bundleID] = AppRow(id: entry.bundleID, name: name(entry.bundleID), isRunning: isRunning)
        }
        for id in used where rows[id] == nil {
            rows[id] = AppRow(id: id, name: name(id), isRunning: running.contains(id))
        }
        let sorted = config.sorted(Array(rows.keys), name: { rows[$0]!.name }).map { rows[$0]! }
        if sorted != apps { apps = sorted }

        let listed = Set(entries.map(\.bundleID))
        let new = listed.subtracting(config.knownApps)
        guard !new.isEmpty else { return }
        var next = config
        if next.hideNewApps, !next.knownApps.isEmpty {
            for id in new where running.contains(id) { next.edit(layout.id) { $0.move(id, to: .hidden) } }
        }
        next.knownApps.formUnion(new)
        config = next
    }

    func rows(in section: Section) -> [AppRow] { apps.filter { layout.section(of: $0.id) == section } }

    func name(_ id: String) -> String {
        if let known = names[id] { return known }
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        let name =
            url.map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") }
            ?? NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.localizedName
            ?? id.components(separatedBy: ".").last ?? id
        names[id] = name
        return name
    }

    /// Helpers inside another app usually have no icon of their own: use the parent app's.
    private static func outermostApp(_ url: URL) -> URL {
        let parts = url.pathComponents
        guard let index = parts.firstIndex(where: { $0.hasSuffix(".app") }) else { return url }
        return URL(fileURLWithPath: NSString.path(withComponents: Array(parts[...index])))
    }

    func icon(_ id: String) -> NSImage {
        if let known = icons[id] { return known }
        let image =
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            .map { NSWorkspace.shared.icon(forFile: Self.outermostApp($0).path) }
            ?? NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.icon
            ?? NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil)!
        icons[id] = image
        return image
    }

    func move(_ id: String, to section: Section, before target: String? = nil) {
        var next = config
        next.edit(layout.id) { $0.move(id, to: section) }
        if target != id {
            var order = apps.map(\.id).filter { $0 != id }
            if let target, let index = order.firstIndex(of: target) {
                order.insert(id, at: index)
            } else {
                order.append(id)
            }
            next.order = order
        }
        config = next
    }

    // MARK: - Opening a hidden icon

    /// Opens the app's menu bar item. `anchor` is where a copied menu is shown.
    func open(_ id: String, secondary: Bool = false, anchor: NSPoint = NSEvent.mouseLocation) {
        guard openingApp == nil else { return }
        guard Trust.isTrusted else {
            showForAWhile(id)
            onOpened()
            return
        }
        openingApp = id
        let entry = engine.entries.first { $0.bundleID == id }
        let ids = [id] + (entry?.helpers ?? [])
        let pids = ids.flatMap(NSRunningApplication.runningApplications(withBundleIdentifier:))
            .map(\.processIdentifier)
        StatusItems.queue.async {
            var targets: [Target] = []
            for pid in pids {
                for (index, element) in StatusItems.items(pid: pid).enumerated() {
                    targets.append(Target(pid: pid, index: index, element: element, label: StatusItems.label(element)))
                }
            }
            DispatchQueue.main.async { self.choose(id, targets, pids: pids, secondary: secondary, anchor: anchor) }
        }
    }

    struct Target {
        let pid: pid_t
        let index: Int
        let element: AXUIElement
        let label: String?
    }

    private func choose(_ id: String, _ targets: [Target], pids: [pid_t], secondary: Bool, anchor: NSPoint) {
        guard let first = targets.first else {
            // An app launched while hidden publishes its item only once it is allowed to show.
            log.info("open: no items published yet")
            lendAndOpen(id, pids: pids, index: 0, secondary: secondary)
            return
        }
        guard targets.count > 1 else {
            open(id, first, secondary: secondary, anchor: anchor)
            return
        }
        let names = targets.enumerated().map { $1.label ?? "\(name(id)) \($0 + 1)" }
        let entries = names.map { MenuPresenter.Entry(title: $0) }
        if let index = MenuPresenter.show(entries, at: anchor)?.first {
            open(id, targets[index], secondary: secondary, anchor: anchor)
        } else {
            openingApp = nil
        }
    }

    private func open(_ id: String, _ target: Target, secondary: Bool, anchor: NSPoint) {
        let wasFrontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid
        StatusItems.queue.async {
            if !secondary, let menu = StatusItems.menu(of: target.element) {
                DispatchQueue.main.async {
                    log.info("open: menu copy")
                    let path = MenuPresenter.show(menu.map(MenuPresenter.Entry.init), at: anchor)
                    self.openingApp = nil
                    self.onOpened()
                    guard let path, let element = Self.element(at: path, in: menu) else { return }
                    StatusItems.queue.async { _ = StatusItems.press(element, timeout: 2) }
                }
                return
            }
            if !secondary {
                DispatchQueue.main.async { self.onOpened() }
                let before = StatusItems.windows(of: target.pid)
                let start = Date()
                let delivered = StatusItems.press(target.element, timeout: 60)
                let blocked = Date().timeIntervalSince(start) > 0.3
                let opened =
                    delivered
                    ? StatusItems.waitForNewWindow(of: target.pid, since: before, timeout: blocked ? 0.1 : 0.8) : []
                let cameForward =
                    !wasFrontmost
                    && NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid
                if blocked || !opened.isEmpty || cameForward {
                    DispatchQueue.main.async {
                        log.info("open: pressed in place")
                        self.openingApp = nil
                    }
                    return
                }
            }
            DispatchQueue.main.async { self.lendAndOpen(id, pids: [target.pid], index: target.index, secondary: secondary) }
        }
    }

    private static func element(at path: [Int], in menu: [MenuEntry]) -> AXUIElement? {
        var level = menu
        var found: AXUIElement?
        for index in path {
            guard level.indices.contains(index) else { return nil }
            found = level[index].element
            level = level[index].children
        }
        return found
    }

    /// Shows the icon for as long as its menu or popover is open.
    private func lendAndOpen(_ id: String, pids: [pid_t], index: Int, secondary: Bool) {
        lent.insert(id)
        apply()
        onOpened()
        StatusItems.queue.async {
            var ok = false
            if let pid = StatusItems.waitForItems(pids: pids, timeout: 3),
                let (element, point) = StatusItems.waitUntilDrawn(pid: pid, index: index, timeout: 3)
            {
                let before = StatusItems.windows(of: pid)
                if secondary || !StatusItems.press(element, timeout: 60) {
                    StatusItems.click(point, secondary: secondary)
                }
                let opened = StatusItems.waitForNewWindow(of: pid, since: before, timeout: 1)
                if !opened.isEmpty { StatusItems.waitUntilClosed(opened, of: pid) }
                ok = true
            }
            DispatchQueue.main.async {
                log.info("open: icon lent, drawn=\(ok, privacy: .public)")
                self.openingApp = nil
                if ok {
                    self.lent.remove(id)
                    self.apply()
                } else {
                    self.showForAWhile(id)
                }
            }
        }
    }

    /// Shows one hidden app's icon in the menu bar for a short time.
    func showForAWhile(_ id: String) {
        lent.insert(id)
        apply()
        DispatchQueue.main.asyncAfter(deadline: .now() + max(5, config.rehideSeconds)) { [weak self] in
            self?.lent.remove(id)
            self?.apply()
        }
    }

    // MARK: - Rules

    func evaluateRules() {
        let next = config.ruleProfile(in: Self.systemState())
        guard next != ruleProfileID else { return }
        ruleProfileID = next
        apply()
    }

    private func updateRuleTimer() {
        ruleTimer?.invalidate()
        ruleTimer = nil
        // Battery and clock rules are the only ones without a notification.
        let polled = config.rules.contains { rule in
            guard rule.isEnabled else { return false }
            switch rule.condition {
            case .onBattery, .batteryBelow, .time: return true
            default: return false
            }
        }
        guard polled else { return }
        let timer = Timer(timeInterval: 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluateRules() }
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        ruleTimer = timer
    }

    static func systemState() -> SystemState {
        var state = SystemState()
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        state.onBattery =
            IOPSGetProvidingPowerSourceType(info).takeUnretainedValue() as String == kIOPSBatteryPowerValue
        let sources = IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef]
        for source in sources {
            let details = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any]
            if details?[kIOPSTypeKey] as? String == kIOPSInternalBatteryType {
                state.batteryLevel = details?[kIOPSCurrentCapacityKey] as? Int
            }
        }
        state.hasExternalDisplay = NSScreen.screens.contains { screen in
            let id = screen.deviceDescription[.init("NSScreenNumber")] as? CGDirectDisplayID ?? 0
            return CGDisplayIsBuiltin(id) == 0
        }
        state.runningApps = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let now = Calendar.current.dateComponents([.hour, .minute], from: Date())
        state.minuteOfDay = (now.hour ?? 0) * 60 + (now.minute ?? 0)
        return state
    }

    // MARK: - Settings

    private func configChanged(from old: Config) {
        guard config != old, !isSample else { return }
        if let data = try? JSONEncoder().encode(config) { UserDefaults.standard.set(data, forKey: "config") }
        if config.hotKeys != old.hotKeys || config.appHotKeys != old.appHotKeys { onHotKeysChange() }
        if config.lightStyle != old.lightStyle || config.darkStyle != old.darkStyle
            || config.sameStyleForDark != old.sameStyleForDark || config.symbol != old.symbol
            || config.roundedScreenCorners != old.roundedScreenCorners || config.spacers != old.spacers
            || config.showOnHover != old.showOnHover || config.showOnScroll != old.showOnScroll
            || config.showOnEmptyClick != old.showOnEmptyClick
        {
            onAppearanceChange()
        }
        if config.rules != old.rules {
            updateRuleTimer()
            evaluateRules()
        }
        if config.profiles != old.profiles || config.activeProfileID != old.activeProfileID {
            apply()
        } else if config.order != old.order {
            refreshApps()
        }
    }

    func nextProfile() {
        guard let index = config.profiles.firstIndex(where: { $0.id == config.activeProfileID }) else { return }
        config.activeProfileID = config.profiles[(index + 1) % config.profiles.count].id
    }

    var launchesAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            objectWillChange.send()
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                log.error("login item: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}

extension Config {
    mutating func edit(_ id: UUID, _ change: (inout Profile) -> Void) {
        guard let index = profiles.firstIndex(where: { $0.id == id }) else { return }
        change(&profiles[index])
    }
}

/// Shows a menu at a screen point and returns the index path of the chosen entry.
@MainActor
enum MenuPresenter {
    struct Entry {
        var title: String
        var enabled = true
        var checked = false
        var separator = false
        var children: [Entry] = []

        init(title: String) { self.title = title }

        init(_ entry: MenuEntry) {
            title = entry.title
            enabled = entry.enabled
            checked = entry.checked
            separator = entry.separator
            children = entry.children.map(Entry.init)
        }
    }

    private final class Chooser: NSObject {
        var path: [Int]?
        @objc func pick(_ item: NSMenuItem) { path = item.representedObject as? [Int] }
    }

    static func show(_ entries: [Entry], at point: NSPoint) -> [Int]? {
        let chooser = Chooser()
        func build(_ entries: [Entry], _ prefix: [Int]) -> NSMenu {
            let menu = NSMenu()
            menu.autoenablesItems = false
            for (index, entry) in entries.enumerated() {
                if entry.separator {
                    menu.addItem(.separator())
                    continue
                }
                let item = NSMenuItem(title: entry.title, action: #selector(Chooser.pick), keyEquivalent: "")
                item.target = chooser
                item.representedObject = prefix + [index]
                item.isEnabled = entry.enabled
                item.state = entry.checked ? .on : .off
                if !entry.children.isEmpty { item.submenu = build(entry.children, prefix + [index]) }
                menu.addItem(item)
            }
            return menu
        }
        build(entries, []).popUp(positioning: nil, at: point, in: nil)
        return chooser.path
    }
}

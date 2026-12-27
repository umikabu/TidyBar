import AppKit
import SwiftUI
import TidyCore

private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class PanelState: ObservableObject {
    @Published var query = ""
    @Published var isSearching = false
    @Published var showsAll = false
    @Published var selection = 0
}

/// The bar below the menu bar with the hidden icons, which doubles as the search window.
@MainActor
final class PanelController {
    private let model: AppModel
    private let state = PanelState()
    private var panel: KeyPanel?
    private var monitors: [Any] = []
    private var closeTimer: Timer?
    private(set) var openedByHover = false
    var anchor: () -> NSRect? = { nil }
    var onVisibilityChange: (Bool) -> Void = { _ in }

    init(model: AppModel) {
        self.model = model
        model.onOpened = { [weak self] in self?.close() }
    }

    var isOpen: Bool { panel?.isVisible ?? false }
    var frame: NSRect? { isOpen ? panel?.frame : nil }

    func toggle(all: Bool) {
        if isOpen, !state.isSearching, state.showsAll == all { close() } else { open(all: all) }
    }

    func open(all: Bool = false, search: Bool = false, byHover: Bool = false) {
        state.query = ""
        state.selection = 0
        state.showsAll = all
        state.isSearching = search
        openedByHover = byHover
        model.refreshTrust()

        let panel = self.panel ?? makePanel()
        self.panel = panel
        let view = PanelView(model: model, state: state, close: { [weak self] in self?.close() })
        let host = NSHostingView(rootView: view)
        host.sizingOptions = [.preferredContentSize, .intrinsicContentSize]
        panel.contentView = host
        place(panel, size: host.fittingSize, search: search)
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        if !byHover { panel.makeKey() }
        installMonitors()
        scheduleClose()
        onVisibilityChange(true)
    }

    func close() {
        guard isOpen else { return }
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        closeTimer?.invalidate()
        panel?.orderOut(nil)
        onVisibilityChange(false)
    }

    private func makePanel() -> KeyPanel {
        let panel = KeyPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        return panel
    }

    private func place(_ panel: NSPanel, size: NSSize, search: Bool) {
        let mouse = NSEvent.mouseLocation
        let icon = anchor()
        let screen =
            NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
        let area = screen.visibleFrame
        let margin = PanelView.margin
        var origin: NSPoint
        if search {
            origin = NSPoint(x: area.midX - size.width / 2, y: area.maxY - area.height * 0.18 - size.height)
        } else {
            let right = icon.flatMap { screen.frame.contains($0.origin) ? $0.midX + 20 + margin.trailing : nil } ?? area.maxX
            origin = NSPoint(x: right - size.width, y: area.maxY - size.height)
        }
        origin.x = min(max(origin.x, area.minX + 12 - margin.leading), area.maxX - size.width - 12 + margin.trailing)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    private func installMonitors() {
        guard monitors.isEmpty else { return }
        if let outside = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown],
            handler: { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.model.openingApp == nil else { return }
                    // The status item handles its own click.
                    if let icon = self.anchor(), icon.contains(NSEvent.mouseLocation) { return }
                    self.close()
                }
            })
        {
            monitors.append(outside)
        }
        if let keys = NSEvent.addLocalMonitorForEvents(
            matching: .keyDown,
            handler: { [weak self] event in
                guard let self, event.window === self.panel else { return event }
                return self.handle(event) ? nil : event
            })
        {
            monitors.append(keys)
        }
    }

    private func handle(_ event: NSEvent) -> Bool {
        let rows = state.rows(model)
        switch event.keyCode {
        case 53:
            close()
        case 36, 76:
            guard rows.indices.contains(state.selection) else { return true }
            model.open(rows[state.selection].id, anchor: menuAnchor)
        case 123 where !state.isSearching, 126:
            state.selection = max(0, state.selection - 1)
        case 124 where !state.isSearching, 125:
            state.selection = min(max(0, rows.count - 1), state.selection + 1)
        default:
            return false
        }
        return true
    }

    private var menuAnchor: NSPoint {
        guard let frame else { return NSEvent.mouseLocation }
        return NSPoint(x: frame.minX + PanelView.margin.leading + 8, y: frame.minY + PanelView.margin.bottom - 10)
    }

    /// Closes the panel by itself once the pointer has been away for the rehide time.
    private func scheduleClose() {
        closeTimer?.invalidate()
        guard model.config.rehide == .timer, !state.isSearching else { return }
        closeTimer = .scheduledTimer(withTimeInterval: max(2, model.config.rehideSeconds), repeats: false) {
            [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let frame = self.frame else { return }
                if frame.contains(NSEvent.mouseLocation) || self.model.openingApp != nil {
                    self.scheduleClose()
                } else {
                    self.close()
                }
            }
        }
    }
}

extension PanelState {
    @MainActor
    func rows(_ model: AppModel) -> [AppRow] {
        if isSearching {
            let all = model.apps.filter(\.isRunning)
            guard !query.isEmpty else { return all }
            return all.filter { $0.name.localizedStandardContains(query) }
        }
        let shown = model.rows(in: .hidden) + (showsAll ? model.rows(in: .alwaysHidden) : [])
        let running = shown.filter(\.isRunning)
        // Groups first, in their own order, then everything else.
        let grouped = model.config.groups.flatMap { group in running.filter { group.members.contains($0.id) } }
        var seen: Set<String> = []
        return (grouped + running).filter { seen.insert($0.id).inserted }
    }
}

struct PanelView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PanelState
    let close: () -> Void
    @FocusState private var isFieldFocused: Bool
    /// Room for the glass's shadow, which the edge of the window would cut off.
    static let margin = EdgeInsets(top: 8, leading: 24, bottom: 32, trailing: 24)

    var body: some View {
        let rows = state.rows(model)
        Group {
            if state.isSearching { search(rows) } else { bar(rows) }
        }
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5) }
        .padding(Self.margin)
        .tint(Brand.cyan)
    }

    @ViewBuilder
    private func bar(_ rows: [AppRow]) -> some View {
        if rows.isEmpty {
            VStack(spacing: 8) {
                Text(emptyText).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button(model.status == .ready ? L("Simge Seç") : L("Kuruluma Devam Et")) {
                    close()
                    model.status == .ready ? SettingsWindow.show() : WelcomeWindow.show()
                }
            }
            .padding(16)
            .frame(width: 260)
        } else {
            let sections = groupedRows(rows)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(sections, id: \.name) { section in
                    if !section.name.isEmpty {
                        Text(section.name).font(.caption).foregroundStyle(.secondary).padding(.horizontal, 6)
                    }
                    let columns = min(10, section.rows.count)
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(38), spacing: 2), count: columns), spacing: 2) {
                        ForEach(section.rows) { row in
                            Tile(
                                model: model, row: row, isSelected: rows.firstIndex(of: row) == state.selection
                            )
                        }
                    }
                    .fixedSize()
                }
            }
            .padding(8)
            .fixedSize()
        }
    }

    private var emptyText: String {
        switch model.status {
        case .needsAccess, .noList: L("Simgeleri gizlemek için önce izin vermen gerekiyor.")
        default:
            model.rows(in: .alwaysHidden).isEmpty
                ? L("Henüz gizli simge yok.")
                : L("Burada gösterilecek simge yok. Her zaman gizli olanlar için ⌥ ile tıkla.")
        }
    }

    private struct Block { let name: String; let rows: [AppRow] }

    private func groupedRows(_ rows: [AppRow]) -> [Block] {
        var rest = rows
        var blocks: [Block] = []
        for group in model.config.groups {
            let members = rest.filter { group.members.contains($0.id) }
            guard !members.isEmpty else { continue }
            rest.removeAll { group.members.contains($0.id) }
            blocks.append(Block(name: group.name, rows: members))
        }
        if !rest.isEmpty { blocks.append(Block(name: blocks.isEmpty ? "" : L("Diğer"), rows: rest)) }
        return blocks
    }

    private func search(_ rows: [AppRow]) -> some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Menü çubuğu simgesi ara", text: $state.query)
                    .textFieldStyle(.plain).font(.title3)
                    .focused($isFieldFocused)
                    .onChange(of: state.query) { state.selection = 0 }
            }
            .padding(14)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                            SearchRow(model: model, row: row, isSelected: index == state.selection)
                        }
                        if rows.isEmpty {
                            Text("Sonuç yok").foregroundStyle(.secondary).padding(24)
                        }
                    }
                    .padding(8)
                }
                .onChange(of: state.selection) { _, index in
                    if rows.indices.contains(index) { proxy.scrollTo(rows[index].id) }
                }
            }
            .frame(height: 280)
        }
        .frame(width: 420)
        .onAppear { isFieldFocused = true }
    }
}

private struct SearchRow: View {
    @ObservedObject var model: AppModel
    let row: AppRow
    let isSelected: Bool
    @State private var isHovered = false

    var body: some View {
        Button {
            model.open(row.id)
        } label: {
            HStack(spacing: 10) {
                Image(nsImage: model.icon(row.id)).resizable().frame(width: 24, height: 24)
                Text(row.name)
                Spacer()
                switch model.layout.section(of: row.id) {
                case .visible: EmptyView()
                case .hidden: Text("Gizli").font(.caption).foregroundStyle(.secondary)
                case .alwaysHidden: Text("Her zaman gizli").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(
                isSelected ? AnyShapeStyle(.tint.opacity(0.25)) : AnyShapeStyle(.primary.opacity(isHovered ? 0.07 : 0)),
                in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .id(row.id)
    }
}

private struct Tile: View {
    @ObservedObject var model: AppModel
    let row: AppRow
    let isSelected: Bool
    @State private var isHovered = false

    var body: some View {
        Image(nsImage: model.icon(row.id))
            .resizable().frame(width: 24, height: 24)
            .opacity(model.openingApp == row.id ? 0.4 : 1)
            .frame(width: 38, height: 34)
            .background(.primary.opacity(isHovered ? 0.12 : isSelected ? 0.07 : 0), in: .rect(cornerRadius: 9))
            .scaleEffect(isHovered ? 1.06 : 1)
            .animation(.spring(duration: 0.2), value: isHovered)
            .overlay(ClickCatcher { secondary, point in model.open(row.id, secondary: secondary, anchor: point) })
            .onHover { isHovered = $0 }
            .help(row.name)
            .accessibilityElement()
            .accessibilityLabel(row.name)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.open(row.id) }
    }
}

/// Left and right clicks with the point under the tile where a menu should hang.
private struct ClickCatcher: NSViewRepresentable {
    let action: (Bool, NSPoint) -> Void

    final class Catcher: NSView {
        var action: (Bool, NSPoint) -> Void = { _, _ in }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {}
        override func mouseUp(with event: NSEvent) { fire(event.modifierFlags.contains(.control)) }
        override func rightMouseDown(with event: NSEvent) {}
        override func rightMouseUp(with event: NSEvent) { fire(true) }
        private func fire(_ secondary: Bool) {
            guard let window, bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
            else { return }
            let frame = window.convertToScreen(convert(bounds, to: nil))
            action(secondary, NSPoint(x: frame.minX, y: frame.minY - 4))
        }
    }

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ view: Catcher, context: Context) { view.action = action }
}

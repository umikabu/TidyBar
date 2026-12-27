import Combine
import SwiftUI
import TidyCore

@MainActor
enum SettingsWindow {
    private static var window: NSWindow?

    static func show() {
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 720, height: 520),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false)
            window.title = "TidyBar"
            window.isReleasedWhenClosed = false
            window.contentMinSize = NSSize(width: 680, height: 460)
            window.contentViewController = NSHostingController(rootView: SettingsView(model: .shared))
            window.setContentSize(NSSize(width: 760, height: 560))
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

enum Pane: String, CaseIterable, Identifiable {
    case layout, general, profiles, shortcuts, look, access
    var id: Self { self }

    var title: String {
        switch self {
        case .layout: L("Düzen")
        case .general: L("Genel")
        case .profiles: L("Profiller")
        case .shortcuts: L("Kısayollar")
        case .look: L("Görünüm")
        case .access: L("İzinler")
        }
    }

    var symbol: String {
        switch self {
        case .layout: "menubar.rectangle"
        case .general: "gearshape"
        case .profiles: "person.crop.rectangle.stack"
        case .shortcuts: "keyboard"
        case .look: "paintbrush"
        case .access: "lock.shield"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State var pane: Pane = .layout
    var opensAccess = true

    var body: some View {
        NavigationSplitView {
            List(Pane.allCases, selection: Binding(get: { pane }, set: { pane = $0 ?? pane })) { pane in
                Label(pane.title, systemImage: pane.symbol)
                    .badge(pane == .access && needsAccess ? Text("!") : nil)
                    .tag(pane)
            }
            .navigationSplitViewColumnWidth(190)
            .safeAreaInset(edge: .top) {
                HStack(spacing: 10) {
                    Image(nsImage: Brand.icon).resizable().frame(width: 38, height: 38)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("TidyBar").font(.headline)
                        Text(summary).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
            }
        } detail: {
            Group {
                switch pane {
                case .layout: LayoutPane(model: model, showAccess: { pane = .access })
                case .general: GeneralPane(model: model)
                case .profiles: ProfilesPane(model: model)
                case .shortcuts: ShortcutsPane(model: model)
                case .look: LookPane(model: model)
                case .access: AccessPane(model: model)
                }
            }
            .navigationTitle(pane.title)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { WindowFooter() }
        .tint(Brand.cyan)
        .onAppear { if opensAccess, needsAccess { pane = .access } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshTrust()
        }
    }

    private var summary: String {
        if model.isPaused { return L("Duraklatıldı") }
        guard model.status == .ready else { return L("İzin bekliyor") }
        let count = model.layout.hidden.union(model.layout.alwaysHidden).count
        return count == 0 ? L("Gizli simge yok") : L("%lld uygulama gizli", count)
    }

    private var needsAccess: Bool { model.status == .needsAccess || model.status == .noList || !model.isTrusted }
}

private struct WindowFooter: View {
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack {
                Text(verbatim: "© 2026 umikabu").fontWeight(.semibold)
                Spacer()
                Text(verbatim: "TidyBar v\(version)").monospaced()
            }
            .font(.caption).foregroundStyle(.secondary)
            .padding(.horizontal, 16).padding(.vertical, 8)
        }
        .background(.bar)
    }
}

// MARK: - Access

struct AccessPane: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section {
                PermissionList(model: model)
                if model.status == .noList {
                    Text("macOS menü çubuğu listesini henüz oluşturmamış. Sistem Ayarları › Menü Çubuğu'nu bir kez açıp geri dön.")
                        .foregroundStyle(.secondary)
                }
                if model.status == .unsupported {
                    Text("macOS listenin biçimini değiştirmiş. TidyBar güvenlik için hiçbir şey yazmıyor.")
                        .foregroundStyle(.red)
                }
            } footer: {
                Text(
                    L("macOS 27.3 ve sonrası, Sistem ve Uygulama Koruması iznini kullanan her uygulama için menü çubuğunda "
                        + "bir gösterge çıkarabilir.")
                )
                .foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Kurulum adımları") { Button("Yeniden Göster") { WelcomeWindow.show() } }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Layout

struct LayoutPane: View {
    @ObservedObject var model: AppModel
    let showAccess: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if model.status != .ready {
                    HStack {
                        Label("Simgeleri gizlemek için izin gerekiyor.", systemImage: "exclamationmark.triangle.fill")
                        Spacer()
                        Button("İzinler", action: showAccess)
                    }
                    .padding(12)
                    .background(.yellow.opacity(0.15), in: .rect(cornerRadius: 10))
                }
                zone(.visible, L("Görünür"), L("Menü çubuğunda her zaman durur."))
                zone(.hidden, L("Gizli"), L("TidyBar simgesine tıklayınca açılır."))
                zone(.alwaysHidden, L("Her zaman gizli"), L("Yalnızca ⌥ ile tıklayınca açılır."))
                Text(
                    L("Simgeleri bölümler arasında sürükle ya da sağ tıkla. macOS 27 gizlemeyi uygulama bazında yapıyor: "
                        + "bir uygulamanın birden çok simgesi varsa birlikte gizlenir. Saat, Wi‑Fi ve Denetim Merkezi gibi "
                        + "macOS simgeleri Sistem Ayarları › Menü Çubuğu'ndan yönetilir.")
                )
                .font(.callout).foregroundStyle(.secondary)
            }
            .padding(20)
        }
    }

    private func zone(_ section: TidyCore.Section, _ title: String, _ subtitle: String) -> some View {
        let rows = model.rows(in: section)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline)
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 6)], spacing: 6) {
                ForEach(rows) { row in chip(row, section) }
            }
            .frame(maxWidth: .infinity, minHeight: 72, alignment: .topLeading)
            .overlay {
                if rows.isEmpty { Text("Buraya sürükle").foregroundStyle(.tertiary) }
            }
            .padding(8)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
            .dropDestination(for: String.self) { ids, _ in
                guard let id = ids.first else { return false }
                model.move(id, to: section)
                return true
            }
        }
    }

    private func chip(_ row: AppRow, _ section: TidyCore.Section) -> some View {
        VStack(spacing: 4) {
            Image(nsImage: model.icon(row.id)).resizable().frame(width: 32, height: 32)
            Text(row.name).font(.caption).lineLimit(1).truncationMode(.middle)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 6)
        .opacity(row.isRunning ? 1 : 0.45)
        .contentShape(.rect)
        .help(row.isRunning ? row.name : L("%@ (şu an kapalı)", row.name))
        .draggable(row.id)
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first else { return false }
            model.move(id, to: section, before: row.id)
            return true
        }
        .contextMenu {
            if section != .visible { Button("Görünür Yap") { model.move(row.id, to: .visible) } }
            if section != .hidden { Button("Gizle") { model.move(row.id, to: .hidden) } }
            if section != .alwaysHidden { Button("Her Zaman Gizle") { model.move(row.id, to: .alwaysHidden) } }
        }
    }
}

// MARK: - General

struct GeneralPane: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section("Başlangıç") {
                Toggle("Oturum açınca başlat", isOn: Binding(
                    get: { model.launchesAtLogin }, set: { model.launchesAtLogin = $0 }))
            }
            Section("Gizli simgeler") {
                Picker("Nerede gösterilsin", selection: $model.config.revealStyle) {
                    Text("Menü çubuğunun altındaki panelde").tag(RevealStyle.panel)
                    Text("Menü çubuğunun içinde").tag(RevealStyle.menuBar)
                }
                Toggle("İşaretçi menü çubuğunun boş yerine gelince göster", isOn: $model.config.showOnHover)
                Toggle("Menü çubuğunun boş yerine tıklayınca göster", isOn: $model.config.showOnEmptyClick)
                Toggle("Menü çubuğunda kaydırınca göster", isOn: $model.config.showOnScroll)
                Toggle("Yeni uygulamaların simgesini gizle", isOn: $model.config.hideNewApps)
            }
            Section("Yeniden gizleme") {
                Picker("Kendiliğinden gizle", selection: $model.config.rehide) {
                    Text("Süre dolunca").tag(RehideMode.timer)
                    Text("Başka uygulamaya geçince").tag(RehideMode.focusChange)
                    Text("Hiçbir zaman").tag(RehideMode.never)
                }
                if model.config.rehide == .timer {
                    Stepper(
                        "\(Int(model.config.rehideSeconds)) saniye", value: $model.config.rehideSeconds, in: 3...60)
                }
            }
            Section {
                ForEach($model.config.groups) { $group in
                    DisclosureGroup {
                        ForEach(model.apps) { app in
                            Toggle(app.name, isOn: Binding(
                                get: { group.members.contains(app.id) },
                                set: { isOn in
                                    if isOn { group.members.insert(app.id) } else { group.members.remove(app.id) }
                                }))
                        }
                        Button("Grubu Sil", role: .destructive) {
                            model.config.groups.removeAll { $0.id == group.id }
                        }
                    } label: {
                        TextField("Grup adı", text: $group.name).labelsHidden()
                    }
                }
                Button("Grup Ekle") { model.config.groups.append(PanelGroup(name: L("Yeni grup"))) }
            } header: {
                Text("Panel grupları")
            } footer: {
                Text("Paneldeki simgeleri başlıklar altında toplar.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Profiles

struct ProfilesPane: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section {
                ForEach($model.config.profiles) { $profile in
                    HStack {
                        Button {
                            model.config.activeProfileID = profile.id
                        } label: {
                            Image(systemName: profile.id == model.config.activeProfileID ? "largecircle.fill.circle" : "circle")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(profile.name) profilini kullan")
                        TextField("Ad", text: $profile.name).labelsHidden()
                        Text("\(profile.hidden.count + profile.alwaysHidden.count) gizli")
                            .foregroundStyle(.secondary).fixedSize()
                        if model.config.profiles.count > 1 {
                            Button("Sil", systemImage: "trash") { remove(profile.id) }
                                .labelStyle(.iconOnly).buttonStyle(.borderless)
                        }
                    }
                }
                Button("Geçerli Düzenden Profil Oluştur") {
                    let base = model.layout
                    let new = Profile(name: L("Yeni profil"), hidden: base.hidden, alwaysHidden: base.alwaysHidden)
                    model.config.profiles.append(new)
                    model.config.activeProfileID = new.id
                }
            } header: {
                Text("Profiller")
            } footer: {
                if let rule = model.ruleProfileID, let profile = model.config.profiles.first(where: { $0.id == rule }) {
                    Text("Şu an bir kural \(profile.name) profilini kullanıyor. Düzen bölümü bu profili değiştirir.")
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                ForEach($model.config.rules) { $rule in RuleRow(model: model, rule: $rule) }
                Menu("Kural Ekle") {
                    Button("Pil kullanılırken") { add(.onBattery) }
                    Button("Pil azalınca") { add(.batteryBelow(20)) }
                    Button("Harici ekran bağlıyken") { add(.externalDisplay) }
                    Button("Belirli saatlerde") { add(.time(start: 9 * 60, end: 18 * 60)) }
                    Menu("Bir uygulama açıkken") {
                        ForEach(regularApps, id: \.0) { id, name in Button(name) { add(.appRunning(id)) } }
                    }
                }
                .fixedSize()
            } header: {
                Text("Kurallar")
            } footer: {
                Text("Koşulu sağlanan ilk kuralın profili kullanılır. Hiçbiri sağlanmazsa seçtiğin profile dönülür.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var regularApps: [(String, String)] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
            .compactMap { app in app.bundleIdentifier.map { ($0, app.localizedName ?? $0) } }
            .sorted { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }
    }

    private func add(_ condition: Condition) {
        model.config.rules.append(Rule(condition: condition, profileID: model.config.activeProfileID))
    }

    private func remove(_ id: UUID) {
        var next = model.config
        next.profiles.removeAll { $0.id == id }
        next.rules.removeAll { $0.profileID == id }
        if next.activeProfileID == id { next.activeProfileID = next.profiles[0].id }
        model.config = next
    }
}

private struct RuleRow: View {
    @ObservedObject var model: AppModel
    @Binding var rule: Rule

    var body: some View {
        HStack {
            Toggle("Etkin", isOn: $rule.isEnabled).labelsHidden()
            condition
            Spacer()
            Picker("Profil", selection: $rule.profileID) {
                ForEach(model.config.profiles) { Text($0.name).tag($0.id) }
            }
            .labelsHidden().fixedSize()
            Button("Sil", systemImage: "trash") { model.config.rules.removeAll { $0.id == rule.id } }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
        }
    }

    @ViewBuilder
    private var condition: some View {
        switch rule.condition {
        case .onBattery: Text("Pil kullanılırken")
        case .externalDisplay: Text("Harici ekran bağlıyken")
        case .appRunning(let id): Text("\(model.name(id)) açıkken")
        case .batteryBelow(let limit):
            Stepper(
                "Pil %\(limit) altındayken",
                value: Binding(get: { limit }, set: { rule.condition = .batteryBelow($0) }), in: 5...95, step: 5)
        case .time(let start, let end):
            HStack(spacing: 4) {
                time(start) { rule.condition = .time(start: $0, end: end) }
                Text("–")
                time(end) { rule.condition = .time(start: start, end: $0) }
            }
        }
    }

    private func time(_ minutes: Int, _ set: @escaping (Int) -> Void) -> some View {
        DatePicker(
            "Saat",
            selection: Binding(
                get: { Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now)! },
                set: {
                    let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
                    set((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
                }), displayedComponents: .hourAndMinute
        )
        .labelsHidden().fixedSize()
    }
}

// MARK: - Shortcuts

struct ShortcutsPane: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section("Genel") {
                ForEach(HotKeyAction.allCases, id: \.self) { action in
                    LabeledContent(title(action)) { HotKeyField(combo: $model.config.hotKeys[action.rawValue]) }
                }
            }
            Section {
                ForEach(model.apps) { app in
                    LabeledContent {
                        HotKeyField(combo: $model.config.appHotKeys[app.id])
                    } label: {
                        HStack {
                            Image(nsImage: model.icon(app.id)).resizable().frame(width: 18, height: 18)
                            Text(app.name)
                        }
                    }
                }
            } header: {
                Text("Uygulama simgeleri")
            } footer: {
                Text("Kısayola basınca simge gizli olsa bile menüsü açılır.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func title(_ action: HotKeyAction) -> String {
        switch action {
        case .toggleHidden: L("Gizli simgeleri göster / gizle")
        case .toggleAlwaysHidden: L("Her zaman gizli olanları göster")
        case .search: L("Simge ara")
        case .nextProfile: L("Sonraki profil")
        case .toggleAutoRehide: L("Kendiliğinden gizlemeyi aç / kapat")
        }
    }
}

// MARK: - Look

struct LookPane: View {
    @ObservedObject var model: AppModel
    private let symbols = ["ellipsis.circle", "chevron.down.circle", "square.grid.2x2", "tray", "circle", "star"]

    var body: some View {
        Form {
            Section("TidyBar simgesi") {
                Picker("Simge", selection: $model.config.symbol) {
                    ForEach(symbols, id: \.self) { Image(systemName: $0).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            Section("Menü çubuğu") {
                Toggle("Açık ve koyu temada aynı", isOn: $model.config.sameStyleForDark)
            }
            StyleEditor(title: model.config.sameStyleForDark ? L("Stil") : L("Açık tema"), style: $model.config.lightStyle)
            if !model.config.sameStyleForDark {
                StyleEditor(title: L("Koyu tema"), style: $model.config.darkStyle)
            }
            Section("Ekran") {
                Toggle("Ekran köşelerini yuvarla", isOn: $model.config.roundedScreenCorners)
            }
            Section {
                ForEach(model.config.spacers.indices, id: \.self) { index in
                    HStack {
                        Slider(value: $model.config.spacers[index], in: 8...80, step: 4) { Text("Boşluk \(index + 1)") }
                        Button("Sil", systemImage: "trash") { model.config.spacers.remove(at: index) }
                            .labelStyle(.iconOnly).buttonStyle(.borderless)
                    }
                }
                Button("Boşluk Ekle") { model.config.spacers.append(16) }
            } header: {
                Text("Boşluklar")
            } footer: {
                Text("Boş alanı ⌘ ile sürükleyip iki simgenin arasına koyabilirsin.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct StyleEditor: View {
    let title: String
    @Binding var style: BarStyle

    var body: some View {
        Section(title) {
            Picker("Renk", selection: $style.fill) {
                Text("Yok").tag(BarFill.none)
                Text("Düz").tag(BarFill.solid)
                Text("Geçişli").tag(BarFill.gradient)
            }
            if style.fill != .none { color(L("Renk 1"), $style.color) }
            if style.fill == .gradient { color(L("Renk 2"), $style.secondColor) }
            Picker("Biçim", selection: $style.shape) {
                Text("Tam").tag(BarShape.full)
                Text("Yuvarlak").tag(BarShape.rounded)
                Text("İki parça").tag(BarShape.split)
            }
            Toggle("Kenarlık", isOn: $style.border)
            if style.border { color(L("Kenarlık rengi"), $style.borderColor) }
            Toggle("Gölge", isOn: $style.shadow)
        }
    }

    private func color(_ title: String, _ value: Binding<RGBA>) -> some View {
        ColorPicker(title, selection: Binding(get: { value.wrappedValue.color }, set: { value.wrappedValue = RGBA($0) }))
    }
}

import Combine
import SwiftUI
import TidyCore

enum Brand {
    static let cyan = Color(nsColor: NSColor(name: nil) { look in
        look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.24, green: 0.82, blue: 0.95, alpha: 1)
            : NSColor(srgbRed: 0.02, green: 0.48, blue: 0.62, alpha: 1)
    })
    static let green = Color(nsColor: NSColor(name: nil) { look in
        look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.30, green: 0.85, blue: 0.45, alpha: 1)
            : NSColor(srgbRed: 0.08, green: 0.52, blue: 0.24, alpha: 1)
    })
    /// Straight from the bundle: macOS may keep showing the previous version's icon after an update.
    static let icon = Bundle.main.image(forResource: "AppIcon") ?? NSApp.applicationIconImage!
}

@MainActor
enum WelcomeWindow {
    private static var window: NSWindow?

    static var isOpen: Bool { window?.isVisible ?? false }

    static func show() {
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 560, height: 600),
                styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            window.title = "TidyBar"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            self.window = window
        }
        window?.contentViewController = NSHostingController(rootView: WelcomeView(model: .shared, close: close))
        window?.setContentSize(NSSize(width: 560, height: 600))
        if !isOpen { window?.center() }
        front()
    }

    static func front() {
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    static func close() { window?.close() }
}

enum WelcomeStep: Int, CaseIterable { case hello, access, pick, done }

struct WelcomeView: View {
    @ObservedObject var model: AppModel
    @State var step: WelcomeStep = .hello
    let close: () -> Void
    @State private var goesForward = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                page
                    .id(step)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .asymmetric(
                                insertion: .move(edge: goesForward ? .trailing : .leading).combined(with: .opacity),
                                removal: .move(edge: goesForward ? .leading : .trailing).combined(with: .opacity)))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            footer
        }
        .frame(width: 560, height: 600)
        .background {
            LinearGradient(
                colors: [Brand.cyan.opacity(0.16), .clear], startPoint: .topLeading, endPoint: .center)
        }
        .background(.background)
        .tint(Brand.cyan)
        .ignoresSafeArea()
        .onAppear {
            // macOS may restart TidyBar after a switch is turned on: carry on from the same step.
            if step == .hello, UserDefaults.standard.bool(forKey: "askedForAccess") { step = .access }
        }
    }

    // MARK: - Pages

    @ViewBuilder
    private var page: some View {
        switch step {
        case .hello:
            Page(
                title: L("TidyBar'a hoş geldin"),
                text: Text("Seçtiğin simgeler menü çubuğundan kalkar, tek tıkla geri gelir.")
            ) {
                Image(nsImage: Brand.icon).resizable().frame(width: 168, height: 168)
            }
        case .access:
            Page(
                title: L("TidyBar'a izin ver"), text: Text("İki anahtarı Sistem Ayarları'nda aç, gerisini TidyBar halleder."),
                top: 48, titleFirst: true
            ) {
                PermissionList(model: model) {
                    WelcomeWindow.front()
                    if model.status == .ready, model.isTrusted { advanceSoon() }
                }
            } extra: {
                if model.status == .noList {
                    Text("macOS menü çubuğu listesini henüz oluşturmamış. Sistem Ayarları › Menü Çubuğu'nu bir kez açıp geri dön.")
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
        case .pick:
            Page(title: L("Neleri gizleyelim?"), text: Text("Sonra istediğin zaman Ayarlar'dan değiştirebilirsin."), top: 48, titleFirst: true) {
                AppPicker(model: model)
            }
        case .done:
            Page(
                title: L("Hazırsın"),
                text: Text(
                    "Gizli simgeler için menü çubuğundaki \(Image(systemName: model.config.symbol)) simgesine tıkla. Her zaman gizli olanlar ⌥ ile açılır."
                )
            ) {
                Image(nsImage: Brand.icon).resizable().frame(width: 128, height: 128)
            } extra: {
                Toggle("Oturum açınca başlat", isOn: Binding(
                    get: { model.launchesAtLogin }, set: { model.launchesAtLogin = $0 }))
                .toggleStyle(.switch)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
            }
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack {
            Button("Geri") { go(-1) }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .opacity(step == .hello ? 0 : 1).disabled(step == .hello)
                .frame(width: 130, alignment: .leading)
            Spacer()
            HStack(spacing: 6) {
                ForEach(WelcomeStep.allCases, id: \.self) { item in
                    Capsule()
                        .fill(item == step ? AnyShapeStyle(Brand.cyan) : AnyShapeStyle(.quaternary))
                        .frame(width: item == step ? 20 : 6, height: 6)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Adım \(step.rawValue + 1) / \(WelcomeStep.allCases.count)")
            Spacer()
            HStack(spacing: 12) {
                Button(action: primary) { Text(primaryTitle).frame(minWidth: 70) }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                    .disabled(step == .access && model.status != .ready)
            }
            .fixedSize()
            .frame(minWidth: 130, alignment: .trailing)
        }
        .padding(.horizontal, 28).padding(.bottom, 24).padding(.top, 12)
    }

    private var primaryTitle: String {
        switch step {
        case .hello: L("Başla")
        case .done: L("Bitir")
        default: L("Devam")
        }
    }

    private func primary() {
        switch step {
        case .done:
            UserDefaults.standard.set(true, forKey: "didSetup")
            UserDefaults.standard.removeObject(forKey: "askedForAccess")
            close()
        default:
            if step == .hello { UserDefaults.standard.set(true, forKey: "askedForAccess") }
            go(1)
        }
    }

    private func go(_ delta: Int) {
        guard let next = WelcomeStep(rawValue: step.rawValue + delta) else { return }
        goesForward = delta > 0
        withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(duration: 0.45, bounce: 0.12)) { step = next }
    }

    /// Leaves the green tick on screen for a moment, then moves on by itself.
    private func advanceSoon() {
        let current = step
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { if step == current { go(1) } }
    }
}

private struct Page<Art: View, Extra: View>: View {
    let title: String
    let text: Text
    var top: CGFloat = 56
    var titleFirst = false
    @ViewBuilder let art: Art
    @ViewBuilder let extra: Extra

    init(
        title: String, text: Text, top: CGFloat = 56, titleFirst: Bool = false, @ViewBuilder art: () -> Art,
        @ViewBuilder extra: () -> Extra = { EmptyView() }
    ) {
        self.title = title
        self.text = text
        self.top = top
        self.titleFirst = titleFirst
        self.art = art()
        self.extra = extra()
    }

    var body: some View {
        VStack(spacing: 14) {
            if !titleFirst { art.frame(maxWidth: .infinity, minHeight: 210) }
            Text(title).font(.system(size: 27, weight: .bold)).multilineTextAlignment(.center)
            text.font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 420)
            if titleFirst { art.padding(.top, 8) }
            extra.padding(.top, 6)
            Spacer(minLength: 0)
        }
        .padding(.top, top).padding(.horizontal, 32)
    }
}

private struct AppPicker: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(model.apps) { app in
                    let isHidden = model.layout.section(of: app.id) != .visible
                    Button {
                        withAnimation(.spring(duration: 0.25)) {
                            model.move(app.id, to: isHidden ? .visible : .hidden, before: app.id)
                        }
                    } label: {
                        VStack(spacing: 6) {
                            Image(nsImage: model.icon(app.id)).resizable().frame(width: 38, height: 38)
                            Text(app.name).font(.caption).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 10).padding(.horizontal, 6)
                        .background(
                            isHidden ? AnyShapeStyle(Brand.cyan.opacity(0.16)) : AnyShapeStyle(.quaternary.opacity(0.5)),
                            in: .rect(cornerRadius: 12))
                        .overlay {
                            if isHidden { RoundedRectangle(cornerRadius: 12).strokeBorder(Brand.cyan, lineWidth: 1.5) }
                        }
                        .overlay(alignment: .topTrailing) {
                            if isHidden {
                                Image(systemName: "eye.slash.fill").font(.caption).foregroundStyle(Brand.cyan).padding(7)
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isHidden ? .isSelected : [])
                }
            }
            .padding(2)
        }
        .scrollIndicators(.automatic)
        .frame(height: 370)
        .overlay {
            if model.apps.isEmpty { Text("Menü çubuğunda simgesi olan uygulama yok.").foregroundStyle(.secondary) }
        }
    }
}

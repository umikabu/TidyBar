import Combine
import SwiftUI
import TidyCore

/// The two switches in System Settings, asked for the way other Mac apps do: the button opens
/// the right page, the user turns TidyBar on, and the row turns green by itself.
struct PermissionList: View {
    enum Kind { case files, control }

    @ObservedObject var model: AppModel
    @State var waiting: Kind?
    var onGranted: () -> Void = {}
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 10) {
            row(
                .files, L("Tam Disk Erişimi"), symbol: "internaldrive.fill", done: model.status == .ready,
                text: model.status == .ready && ListFileAccess.isGranted
                    ? L("Daha önce verdiğin dosya izni yeterli, bu anahtarı açman gerekmiyor.")
                    : L("Simgeleri gizlemek için gerekli. macOS hangi simgelerin görüneceğini korumalı bir dosyada tutar. "
                        + "Bu izin bütün dosyaları kapsar, TidyBar yalnızca o dosyayı okur ve değiştirir."))
            row(
                .control, L("Sistem ve Uygulama Koruması"), symbol: "cursorarrow.click.2", done: model.isTrusted,
                text: L("Gizli bir simgeyi tek tıkla açmak için gerekli. TidyBar bu izinle menü çubuğu simgelerini bulup "
                    + "onlara basar. Vermeden de gizleyebilirsin."))
        }
        .onReceive(tick) { _ in model.refreshAccess() }
        .onChange(of: model.status) { _, status in if status == .ready { granted(.files) } }
        .onChange(of: model.isTrusted) { _, trusted in if trusted { granted(.control) } }
    }

    private func granted(_ kind: Kind) {
        guard waiting == kind else { return }
        withAnimation { waiting = nil }
        onGranted()
    }

    private func ask(_ kind: Kind) {
        withAnimation(.spring(duration: 0.35)) { waiting = kind }
        switch kind {
        case .files: Trust.openFullDiskSettings()
        case .control:
            Trust.request()
            Trust.openSettings()
        }
    }

    private func row(_ kind: Kind, _ title: String, symbol: String, done: Bool, text: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 18, weight: .medium)).foregroundStyle(Brand.cyan)
                    .frame(width: 40, height: 40)
                    .background(Brand.cyan.opacity(0.14), in: .rect(cornerRadius: 10))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline)
                    Text(text).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if done {
                    Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(Brand.green)
                        .transition(.scale.combined(with: .opacity)).accessibilityLabel("İzin verildi")
                } else {
                    Button("İzin Ver") { ask(kind) }.fixedSize()
                }
            }
            if waiting == kind, !done {
                HStack(spacing: 12) {
                    Image(nsImage: Brand.icon).resizable().frame(width: 40, height: 40)
                        .onDrag { NSItemProvider(contentsOf: Bundle.main.bundleURL) ?? NSItemProvider() }
                        .accessibilityLabel("TidyBar uygulaması")
                    Text(
                        kind == .files
                            ? L("Açılan listede TidyBar'ın anahtarını aç. Listede yoksa + ile ekle ya da bu simgeyi oraya sürükle.")
                            : L("Açılan listede TidyBar'a tüm uygulamalar için izin ver. Listede yoksa + ile ekle ya da bu simgeyi oraya sürükle.")
                    )
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(10)
                .background {
                    RoundedRectangle(cornerRadius: 10).strokeBorder(
                        Brand.cyan.opacity(0.5), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                }
            }
        }
        .padding(14)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 14))
        .animation(.spring(duration: 0.35), value: done)
    }
}

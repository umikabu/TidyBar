// Development tool, left out of releases: build with TIDYBAR_TOOLS=1.
#if TIDYBAR_TOOLS
import ScreenCaptureKit
import SwiftUI
import TidyCore

/// Takes screenshots of TidyBar's real windows, with example settings: `TidyBar --snapshots <folder>`.
///
/// macOS lets an app capture its own windows without the Screen Recording permission. The windows
/// sit just above the desktop, behind everything else, so they don't get in the way.
@MainActor
enum Snapshots {
    static func runIfAsked() -> Bool {
        let args = CommandLine.arguments
        guard let index = args.firstIndex(of: "--snapshots"), args.indices.contains(index + 1) else { return false }
        let folder = URL(fileURLWithPath: args[index + 1])
        NSApp.finishLaunching()
        let model = AppModel.sample()
        for look in [NSAppearance.Name.darkAqua, .aqua] {
            let suffix = look == .darkAqua ? "dark" : "light"
            let backdrop = Backdrop.window()
            backdrop.orderFrontRegardless()
            for pane in Pane.allCases where pane != .access {
                let window = shot(
                    SettingsView(model: model, pane: pane, opensAccess: false), look,
                    [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], NSSize(width: 760, height: 640))
                window.title = pane.title
                capture([window], to: folder.appending(path: "\(pane.rawValue)-\(suffix).png"))
            }
            let ask = AppModel.sample(status: .needsAccess)
            let steps: [(String, AppModel, WelcomeStep)] = [
                ("hello", model, .hello), ("permissions", ask, .access), ("pick", model, .pick), ("done", model, .done),
            ]
            for (name, model, step) in steps {
                let window = shot(
                    WelcomeView(model: model, step: step, close: {}), look, [.titled, .closable, .fullSizeContentView],
                    NSSize(width: 560, height: 600))
                window.titlebarAppearsTransparent = true
                window.titleVisibility = .hidden
                capture([window], to: folder.appending(path: "\(name)-\(suffix).png"))
            }
            for search in [false, true] {
                let state = PanelState()
                state.isSearching = search
                let window = shot(PanelView(model: model, state: state, close: {}), look, [.borderless], nil)
                window.isOpaque = false
                window.backgroundColor = .clear
                window.hasShadow = false
                capture(
                    [backdrop, window], around: window, to: folder.appending(path: "\(search ? "search" : "panel")-\(suffix).png"))
            }
            backdrop.orderOut(nil)
        }
        return true
    }

    private static func shot(
        _ view: some View, _ look: NSAppearance.Name, _ style: NSWindow.StyleMask, _ size: NSSize?
    ) -> NSWindow {
        let window = ActiveWindow(contentRect: .zero, styleMask: style, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: look)
        let host = NSHostingController(rootView: view.environment(\.controlActiveState, .key))
        window.contentViewController = host
        window.setContentSize(size ?? host.view.fittingSize)
        window.center()
        window.level = Backdrop.level
        return window
    }

    private static func capture(_ windows: [NSWindow], around: NSWindow? = nil, to url: URL) {
        let window = around ?? windows[0]
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        // The sidebar has the keyboard, not the first text field.
        if around == nil { window.makeFirstResponder(window.contentView.flatMap(list)) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        let numbers = Set(windows.map { CGWindowID($0.windowNumber) })
        let number = CGWindowID(window.windowNumber)
        var done = false
        Task {
            do {
                let content = try await SCShareableContent.currentProcess
                let settings = SCStreamConfiguration()
                settings.showsCursor = false
                settings.scalesToFit = true
                settings.captureResolution = .best
                settings.ignoreShadowsSingleWindow = true
                let filter: SCContentFilter
                guard let target = content.windows.first(where: { $0.windowID == number }) else {
                    throw CocoaError(.featureUnsupported)
                }
                var size = target.frame.size
                if around != nil, let display = content.displays.first(where: { $0.frame.intersects(target.frame) }) {
                    filter = SCContentFilter(
                        display: display, including: content.windows.filter { numbers.contains($0.windowID) })
                    // The desktop below a 590 point wide piece of menu bar: the panel hangs from
                    // TidyBar's icon there, the search window sits in the middle.
                    let frame = target.frame
                    var area = CGRect(x: frame.midX - 295, y: frame.minY, width: 590, height: 469)
                    if frame.height > 200 {
                        area.origin.y = frame.midY - 235
                    } else {
                        area.origin.x = frame.maxX - PanelView.margin.trailing - 482
                    }
                    settings.sourceRect = area.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
                    size = area.size
                } else {
                    filter = SCContentFilter(desktopIndependentWindow: target)
                }
                settings.width = Int(size.width * 2)
                settings.height = Int(size.height * 2)
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: settings)
                try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
            } catch {
                print("\(url.lastPathComponent): \(error)")
            }
            done = true
        }
        let limit = Date().addingTimeInterval(5)
        while !done, Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        if !done { print("\(url.lastPathComponent): no answer from macOS") }
        window.orderOut(nil)
    }
}

@MainActor
private func list(in view: NSView) -> NSView? {
    view is NSTableView ? view : view.subviews.lazy.compactMap(list).first
}

/// Looks like the window in use without taking the keyboard from whoever is at the Mac.
private final class ActiveWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    override var canBecomeKey: Bool { false }
    // Sharp text in the pictures even when they are taken on a display that isn't Retina.
    override var backingScaleFactor: CGFloat { 2 }
    // AppKit asks these before drawing colored window buttons and switches.
    @objc(_hasActiveAppearance) var hasActiveAppearance: Bool { true }
    @objc(_hasActiveAppearanceIgnoringKeyFocus) var hasActiveAppearanceIgnoringKeyFocus: Bool { true }
    @objc(_hasActiveControls) var hasActiveControls: Bool { true }
    @objc(_hasKeyAppearance) var hasKeyAppearance: Bool { true }
    @objc(_hasMainAppearance) var hasMainAppearance: Bool { true }
}

private enum Backdrop {
    static let level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)

    @MainActor
    static func window() -> NSWindow {
        let size = NSSize(width: 1300, height: 1200)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.level = level
        let colors = [Color(red: 0.3, green: 0.42, blue: 0.6), Color(red: 0.1, green: 0.15, blue: 0.3)]
        window.contentView = NSHostingView(
            rootView: LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
        window.setContentSize(size)
        window.center()
        return window
    }
}
#endif

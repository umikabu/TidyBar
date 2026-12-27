import AppKit
import SwiftUI
import TidyCore

/// Draws the tint, border and shape behind the menu bar, one click-through window per display.
@MainActor
final class AppearanceController {
    private let model: AppModel
    private var bars: [NSWindow] = []
    private var corners: [NSWindow] = []
    private var themeObserver: NSKeyValueObservation?
    private var observers: [NSObjectProtocol] = []

    init(model: AppModel) {
        self.model = model
        themeObserver = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            DispatchQueue.main.async { self?.update() }
        }
        observers.append(
            NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.update() } })
        observers.append(
            NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { if self?.style.shape == .split { self?.update() } }
            })
    }

    private var style: BarStyle {
        let isDark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return isDark && !model.config.sameStyleForDark ? model.config.darkStyle : model.config.lightStyle
    }

    func update() {
        (bars + corners).forEach { $0.orderOut(nil) }
        bars = []
        corners = []
        let style = self.style
        if !style.isPlain {
            if style.shape == .split, Trust.isTrusted {
                measureSplit { [weak self] gap in self?.showBars(style, gap: gap) }
            } else {
                showBars(style, gap: nil)
            }
        }
        if model.config.roundedScreenCorners {
            for screen in NSScreen.screens {
                let window = Self.window(frame: screen.frame, level: .screenSaver)
                window.contentView = NSHostingView(rootView: ScreenCorners())
                window.orderFrontRegardless()
                corners.append(window)
            }
        }
    }

    private func showBars(_ style: BarStyle, gap: ClosedRange<CGFloat>?) {
        bars.forEach { $0.orderOut(nil) }
        bars = NSScreen.screens.map { screen in
            let height = max(24, screen.frame.maxY - screen.visibleFrame.maxY)
            let extra: CGFloat = style.shadow ? 8 : 0
            let frame = NSRect(
                x: screen.frame.minX, y: screen.frame.maxY - height - extra, width: screen.frame.width,
                height: height + extra)
            // Just below the menu bar's own level, so its text and icons stay on top.
            let level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) - 1)
            let window = Self.window(frame: frame, level: level)
            let isMain = screen == NSScreen.screens.first
            window.contentView = NSHostingView(
                rootView: BarBackground(style: style, height: height, gap: isMain ? gap : nil))
            window.orderFrontRegardless()
            return window
        }
    }

    /// The empty stretch between the app's menus and the status items, on the main display.
    private func measureSplit(_ done: @escaping @MainActor (ClosedRange<CGFloat>?) -> Void) {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let pids = model.apps.filter { $0.isRunning && model.layout.section(of: $0.id) == .visible }
            .flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0.id) }
            .map(\.processIdentifier)
        let width = NSScreen.screens.first?.frame.width ?? 0
        StatusItems.queue.async {
            var left: CGFloat = 0
            if let front,
                let bar = StatusItems.value(AXUIElementCreateApplication(front), kAXMenuBarAttribute)
            {
                for menu in StatusItems.children(bar as! AXUIElement) {
                    left = max(left, StatusItems.frame(menu)?.maxX ?? 0)
                }
            }
            var right = width
            for pid in pids {
                for item in StatusItems.items(pid: pid) {
                    if let frame = StatusItems.frame(item), frame.minX > left, frame.minY < 40 {
                        right = min(right, frame.minX)
                    }
                }
            }
            let gap = left > 0 && right < width && right - left > 60 ? (left + 8)...(right - 8) : nil
            DispatchQueue.main.async { done(gap) }
        }
    }

    private static func window(frame: NSRect, level: NSWindow.Level) -> NSWindow {
        let window = BarPanel(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.level = level
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        window.setFrame(frame, display: true)
        return window
    }
}

/// AppKit pushes ordinary windows out of the menu bar; this one belongs there.
private final class BarPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

extension RGBA {
    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }

    init(_ color: Color) {
        let c = NSColor(color).usingColorSpace(.sRGB) ?? .clear
        self.init(c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent)
    }
}

struct BarBackground: View {
    let style: BarStyle
    let height: CGFloat
    let gap: ClosedRange<CGFloat>?

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            switch style.shape {
            case .full:
                piece(Rectangle(), x: 0, width: width, inset: 0)
            case .split where gap != nil:
                piece(Capsule(), x: 6, width: gap!.lowerBound - 6, inset: 2)
                piece(Capsule(), x: gap!.upperBound, width: width - gap!.upperBound - 6, inset: 2)
            default:
                piece(Capsule(), x: 6, width: width - 12, inset: 2)
            }
        }
    }

    private func piece(_ shape: some InsettableShape, x: CGFloat, width: CGFloat, inset: CGFloat) -> some View {
        shape
            .fill(fill)
            .overlay { if style.border { shape.strokeBorder(style.borderColor.color, lineWidth: 1) } }
            .shadow(color: .black.opacity(style.shadow ? 0.35 : 0), radius: 4, y: 2)
            .frame(width: max(0, width), height: height - inset * 2)
            .offset(x: x, y: inset)
    }

    private var fill: AnyShapeStyle {
        switch style.fill {
        case .none: AnyShapeStyle(.clear)
        case .solid: AnyShapeStyle(style.color.color)
        case .gradient:
            AnyShapeStyle(
                LinearGradient(
                    colors: [style.color.color, style.secondColor.color], startPoint: .leading, endPoint: .trailing))
        }
    }
}

private struct ScreenCorners: View {
    var body: some View {
        Rectangle().fill(.black)
            .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).blendMode(.destinationOut) }
            .compositingGroup()
            .ignoresSafeArea()
    }
}

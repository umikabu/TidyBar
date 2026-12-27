import AppKit
import ApplicationServices
import TidyCore

/// The two permissions TidyBar uses. Full Disk Access is how the list file is reached, to hide icons;
/// Accessibility is only needed to open a hidden icon straight from the panel.
enum Trust {
    /// macOS 27.3 splits the grant; only "every app" lets TidyBar open any app's icon.
    static var isTrusted: Bool { check(prompt: false) }

    /// Adds TidyBar to the system's list (27.3 shows no dialog of its own).
    static func request() { _ = check(prompt: true) }

    static func openSettings() {
        NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    /// macOS has no switch for the list file alone; this one covers it.
    static func openFullDiskSettings() {
        NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }

    private static func check(prompt: Bool) -> Bool {
        var options: [String: Any] = ["AXTrustedCheckOptionPrompt": prompt]
        if #available(macOS 27.3, *) {
            options[kAXTrustedCheckOptionTargetBundleIdentifier as String] = kAXTrustedCheckTargetAllApplications
        }
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }
}

/// Access to the single list file, granted in the file panel of the first builds.
@MainActor
enum ListFileAccess {
    private static let bookmarkKey = "listFileBookmark"
    private static var active: URL?
    static var isGranted: Bool { active != nil }

    /// Renews access from the saved bookmark.
    static func restore() {
        guard active == nil, let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return }
        var stale = false
        guard
            let url = try? URL(
                resolvingBookmarkData: data, options: .withSecurityScope, bookmarkDataIsStale: &stale),
            url.startAccessingSecurityScopedResource()
        else { return }
        active = url
        if stale { save(url) }
    }

    private static func save(_ url: URL) {
        if let data = try? url.bookmarkData(options: .withSecurityScope) {
            UserDefaults.standard.set(data, forKey: bookmarkKey)
        }
    }
}

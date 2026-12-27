import CoreFoundation
import Foundation

public enum ListReadError: Error, Equatable, Sendable {
    /// The file exists but macOS has not given TidyBar access to it.
    case needsAccess
    /// MenuBarAgent has not written the list yet.
    case missing
    case syncFailed
}

@MainActor
public protocol ListStore: AnyObject {
    func read() -> Result<Data, ListReadError>
    func write(_ data: Data) -> Bool
}

/// The real list, through CFPreferences on the file's absolute path (what `defaults write
/// <path>` does), so cfprefsd tells MenuBarAgent about the change.
@MainActor
public final class SystemListStore: ListStore {
    public nonisolated static let fileURL = URL(
        fileURLWithPath: NSHomeDirectory()
            + "/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist"
    )
    private let domain = SystemListStore.fileURL.deletingPathExtension().path as CFString

    public init() {}

    public func read() -> Result<Data, ListReadError> {
        let descriptor = open(Self.fileURL.path, O_RDONLY)
        guard descriptor >= 0 else { return .failure(errno == ENOENT ? .missing : .needsAccess) }
        close(descriptor)
        // MenuBarAgent adds entries while we run; never work from a cached copy.
        guard sync() else { return .failure(.syncFailed) }
        let keys = CFPreferencesCopyKeyList(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [Any]
        guard let keys, !keys.isEmpty else { return .failure(.needsAccess) }
        guard
            let data = CFPreferencesCopyValue(
                TrackedList.key as CFString, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? Data
        else { return .failure(.missing) }
        return .success(data)
    }

    public func write(_ data: Data) -> Bool {
        CFPreferencesSetValue(
            TrackedList.key as CFString, data as CFData, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        return sync()
    }

    private func sync() -> Bool {
        CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }
}

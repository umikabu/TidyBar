import CoreFoundation
import Foundation

/// macOS 27's "Allow in the Menu Bar" list (System Settings › Menu Bar).
///
/// Stored under `trackedApplications` as a property list array that alternates keys and entries:
///
///     [ {bundle: {_0: "com.example.app"}},
///       {isAllowed: true, location: {bundle: {_0: …}},
///        menuItemLocations: [{bundle: {_0: …}}, {adhocBinary: {_0: {relative: …}}}, …], …}, … ]
///
/// `menuItemLocations` names the processes whose items the entry switches, by bundle ID or by
/// the path of their binary. macOS applies `isAllowed` to those and only those. When a process
/// known by path shows an icon, a tool run from the app's terminal for one, macOS swaps the
/// list for that path, which leaves the app's own icon out.
///
/// MenuBarAgent owns the entries. TidyBar flips `isAllowed` on entries that already exist,
/// lists the app itself where macOS dropped it, and writes every other field back as it was read.
///
/// The format was documented by the MIT licensed CapyBar project; see THIRD_PARTY.md.
public struct TrackedList {
    public static let key = "trackedApplications"

    public struct Entry: Equatable, Sendable {
        public let bundleID: String
        public let isAllowed: Bool
        /// Processes whose items this entry switches (login item helpers and the like).
        public let helpers: [String]
        /// Whether the entry names the app itself among its item locations. macOS switches only
        /// what an entry names.
        public let listsItself: Bool

        public init(bundleID: String, isAllowed: Bool, helpers: [String] = [], listsItself: Bool = true) {
            self.bundleID = bundleID
            self.isAllowed = isAllowed
            self.helpers = helpers
            self.listsItself = listsItself
        }
    }

    public enum FormatError: Error, Equatable, Sendable {
        case unreadable
        case unpaired
        case unknownEntry(Int)
    }

    private var raw: [Any]
    private let format: PropertyListSerialization.PropertyListFormat

    /// Fails on anything unfamiliar, so an unknown format is never written back.
    public init(data: Data) throws {
        var format = PropertyListSerialization.PropertyListFormat.binary
        guard let raw = try? PropertyListSerialization.propertyList(from: data, format: &format) as? [Any]
        else { throw FormatError.unreadable }
        guard raw.count.isMultiple(of: 2) else { throw FormatError.unpaired }
        for index in stride(from: 1, to: raw.count, by: 2) {
            guard let entry = raw[index] as? NSDictionary, Self.allowed(entry) != nil
            else { throw FormatError.unknownEntry(index) }
        }
        self.raw = raw
        self.format = format
    }

    public func encoded() throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: raw, format: format, options: 0)
    }

    public var entries: [Entry] {
        stride(from: 0, to: raw.count, by: 2).compactMap { index in
            guard let id = Self.bundleID(raw[index]), let entry = raw[index + 1] as? NSDictionary,
                let allowed = Self.allowed(entry)
            else { return nil }
            let helpers = (entry["menuItemLocations"] as? [Any] ?? []).compactMap(Self.bundleID)
            return Entry(
                bundleID: id, isAllowed: allowed, helpers: helpers.filter { $0 != id },
                listsItself: Self.lists(entry, id))
        }
    }

    /// Sets `isAllowed` on every entry keyed by one of `keys` and makes each of them list the app
    /// itself, or macOS would leave the app's own icon as it was.
    public mutating func set(_ allowed: Bool, for keys: Set<String>) {
        for index in stride(from: 0, to: raw.count, by: 2) {
            guard let id = Self.bundleID(raw[index]), keys.contains(id), let entry = raw[index + 1] as? NSDictionary
            else { continue }
            let listed = Self.lists(entry, id)
            guard Self.allowed(entry) != allowed || !listed else { continue }
            let copy = NSMutableDictionary(dictionary: entry)
            copy["isAllowed"] = allowed ? kCFBooleanTrue : kCFBooleanFalse
            if !listed {
                copy["menuItemLocations"] = (entry["menuItemLocations"] as? [Any] ?? []) + [["bundle": ["_0": id]]]
            }
            raw[index + 1] = copy
        }
    }

    private static func lists(_ entry: NSDictionary, _ id: String) -> Bool {
        (entry["menuItemLocations"] as? [Any] ?? []).contains { bundleID($0) == id }
    }

    private static func bundleID(_ key: Any) -> String? {
        ((key as? NSDictionary)?["bundle"] as? NSDictionary)?["_0"] as? String
    }

    private static func allowed(_ entry: NSDictionary) -> Bool? {
        guard let value = entry["isAllowed"], CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID()
        else { return nil }
        return (value as? NSNumber)?.boolValue
    }
}

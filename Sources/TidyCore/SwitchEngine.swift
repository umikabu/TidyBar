import Foundation

/// Hides apps by switching them off in macOS's own list, and remembers which switches it
/// turned off so that it only ever turns its own back on.
@MainActor
public final class SwitchEngine {
    public enum Status: Equatable, Sendable {
        case ready, needsAccess, noList, unsupported, failed
    }

    public struct Outcome: Equatable, Sendable {
        public var status: Status = .ready
        /// Apps the user switched back on in System Settings; the caller should unhide them.
        public var released: Set<String> = []
        /// Wanted apps macOS has not listed yet.
        public var unlisted: Set<String> = []
        public var wrote = false
    }

    private let store: any ListStore
    private let defaults: UserDefaults
    private let ownBundleID: String
    private static let ledgerKey = "switchedOffByTidyBar"
    /// Times per run TidyBar lists one app in its own entry again.
    static let listAgainLimit = 3
    private var listedAgain: [String: Int] = [:]

    public private(set) var status: Status = .noList
    public private(set) var entries: [TrackedList.Entry] = []

    public init(store: any ListStore, defaults: UserDefaults, ownBundleID: String) {
        self.store = store
        self.defaults = defaults
        self.ownBundleID = ownBundleID
    }

    /// Entries TidyBar switched off and has not confirmed back on.
    public private(set) var ledger: Set<String> {
        get { Set(defaults.stringArray(forKey: Self.ledgerKey) ?? []) }
        set {
            defaults.set(newValue.sorted(), forKey: Self.ledgerKey)
            defaults.synchronize()
        }
    }

    public func canSwitch(_ id: String) -> Bool {
        !id.isEmpty && id != ownBundleID && !id.hasPrefix("com.apple.")
    }

    /// The list entry that switches `id`: its own, or the app it is a helper of.
    public static func key(for id: String, in entries: [TrackedList.Entry]) -> String? {
        if entries.contains(where: { $0.bundleID == id }) { return id }
        return entries.first { $0.helpers.contains(id) }?.bundleID
    }

    @discardableResult
    public func refresh() -> Status {
        _ = load()
        return status
    }

    /// Makes the list match `hidden`. `userIsInSettings` tells a switch the user turned on in
    /// System Settings from one MenuBarAgent reset by itself.
    @discardableResult
    public func apply(hidden: Set<String>, userIsInSettings: Bool = false) -> Outcome {
        for _ in 0..<3 {
            guard let (data, list) = load() else { return Outcome(status: status) }
            var outcome = Outcome()
            let owned = ledger
            let state = Dictionary(list.entries.map { ($0.bundleID, $0.isAllowed) }, uniquingKeysWith: { $0 || $1 })
            let listed = Dictionary(list.entries.map { ($0.bundleID, $0.listsItself) }, uniquingKeysWith: { $0 && $1 })

            var wanted: Set<String> = []
            for id in hidden where canSwitch(id) {
                guard let key = Self.key(for: id, in: list.entries), canSwitch(key) else {
                    outcome.unlisted.insert(id)
                    continue
                }
                if userIsInSettings, owned.contains(key), state[key] == true {
                    outcome.released.insert(id)
                } else {
                    wanted.insert(key)
                }
            }

            let turnOff = wanted.filter { state[$0] == true }
            let turnOn = owned.subtracting(wanted).filter { state[$0] == false }
            // An entry missing from the list stays recorded: macOS may list it again.
            let settled = owned.subtracting(wanted).filter { state[$0] == true }
            // Off, but the entry does not list the app itself, so macOS leaves its own icon on.
            // macOS drops the line again whenever a tool run from the app shows an icon; TidyBar
            // puts it back, but never argues with a macOS that will not keep it.
            let listAgain = wanted.filter {
                state[$0] == false && listed[$0] != true && listedAgain[$0, default: 0] < Self.listAgainLimit
            }

            guard !turnOff.isEmpty || !turnOn.isEmpty || !listAgain.isEmpty else {
                if !settled.isEmpty { ledger = owned.subtracting(settled) }
                return outcome
            }

            // Record before writing, so a crash in between can never strand a hidden icon.
            ledger = owned.union(turnOff).subtracting(settled)

            var next = list
            next.set(false, for: turnOff.union(listAgain))
            next.set(true, for: turnOn)
            guard let encoded = try? next.encoded() else {
                ledger = owned
                return fail()
            }
            guard case .success(let fresh) = store.read(), fresh == data else {
                ledger = owned
                continue
            }
            guard store.write(encoded), let (_, after) = load() else { return fail() }
            for id in listAgain { listedAgain[id, default: 0] += 1 }

            let now = Dictionary(after.entries.map { ($0.bundleID, $0.isAllowed) }, uniquingKeysWith: { $0 || $1 })
            ledger = ledger.subtracting(turnOn.filter { now[$0] == true })
            outcome.wrote = true
            if turnOff.contains(where: { now[$0] == true }) || turnOn.contains(where: { now[$0] == false }) {
                status = .failed
                outcome.status = .failed
            }
            return outcome
        }
        return fail()
    }

    /// Turns every switch TidyBar turned off back on. False if any is still off.
    @discardableResult
    public func restoreAll() -> Bool {
        let outcome = apply(hidden: [])
        guard outcome.status == .ready else { return ledger.isEmpty }
        return ledger.isDisjoint(with: Set(entries.map(\.bundleID)))
    }

    private func fail() -> Outcome {
        status = .failed
        return Outcome(status: .failed)
    }

    private func load() -> (Data, TrackedList)? {
        switch store.read() {
        case .failure(.needsAccess): status = .needsAccess
        case .failure(.missing): status = .noList
        case .failure(.syncFailed): status = .failed
        case .success(let data):
            guard let list = try? TrackedList(data: data) else {
                status = .unsupported
                return nil
            }
            status = .ready
            entries = list.entries
            return (data, list)
        }
        return nil
    }
}

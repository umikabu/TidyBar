import Foundation
import Testing

@testable import TidyCore

@MainActor
final class FakeStore: ListStore {
    var data: Data
    var error: ListReadError?
    var writes = 0
    var beforeSecondRead: (() -> Void)?
    var afterWrite: (() -> Void)?
    private var reads = 0

    init(_ apps: [(String, Bool, [String])]) {
        data = Self.encode(apps)
    }

    static func encode(_ apps: [(String, Bool, [String])]) -> Data {
        var raw: [Any] = []
        for (id, allowed, helpers) in apps {
            raw.append(["bundle": ["_0": id]])
            raw.append([
                "isAllowed": allowed, "extra": "keep-\(id)",
                "menuItemLocations": ([id] + helpers).map { ["bundle": ["_0": $0]] },
            ])
        }
        return try! PropertyListSerialization.data(fromPropertyList: raw, format: .binary, options: 0)
    }

    func read() -> Result<Data, ListReadError> {
        if let error { return .failure(error) }
        reads += 1
        if reads == 2, let hook = beforeSecondRead {
            beforeSecondRead = nil
            hook()
        }
        return .success(data)
    }

    func write(_ data: Data) -> Bool {
        writes += 1
        self.data = data
        afterWrite?()
        return true
    }

    /// What macOS does when a tool run from the app shows an icon: it records the tool in the
    /// app's entry instead of the app itself.
    func itemsComeFromTools(of id: String, at paths: [String]) {
        var raw = try! PropertyListSerialization.propertyList(from: data, format: nil) as! [Any]
        for index in stride(from: 0, to: raw.count, by: 2)
        where ((raw[index] as? NSDictionary)?["bundle"] as? NSDictionary)?["_0"] as? String == id {
            raw[index + 1] = [
                "isAllowed": (raw[index + 1] as! NSDictionary)["isAllowed"] ?? true,
                "menuItemLocations": paths.map { ["adhocBinary": ["_0": ["relative": $0]]] as [String: Any] },
            ] as [String: Any]
        }
        data = try! PropertyListSerialization.data(fromPropertyList: raw, format: .binary, options: 0)
    }

    /// Whether `id`'s entry lists the app itself among its item locations.
    func lists(_ id: String) -> Bool {
        let raw = try! PropertyListSerialization.propertyList(from: data, format: nil) as! [Any]
        for index in stride(from: 0, to: raw.count, by: 2)
        where ((raw[index] as? NSDictionary)?["bundle"] as? NSDictionary)?["_0"] as? String == id {
            let locations = (raw[index + 1] as? NSDictionary)?["menuItemLocations"] as? [Any] ?? []
            return locations.contains { (($0 as? NSDictionary)?["bundle"] as? NSDictionary)?["_0"] as? String == id }
        }
        return false
    }

    var state: [String: Bool] {
        let list = try! TrackedList(data: data)
        return Dictionary(uniqueKeysWithValues: list.entries.map { ($0.bundleID, $0.isAllowed) })
    }
}

@MainActor
struct EngineTests {
    let defaults: UserDefaults = {
        let name = "tidybar-tests-\(UUID().uuidString)"
        return UserDefaults(suiteName: name)!
    }()

    func engine(_ store: FakeStore) -> SwitchEngine {
        SwitchEngine(store: store, defaults: defaults, ownBundleID: "own.app")
    }

    @Test func hidesAndRestores() {
        let store = FakeStore([("a", true, []), ("b", true, [])])
        let engine = engine(store)
        #expect(engine.apply(hidden: ["a"]).status == .ready)
        #expect(store.state == ["a": false, "b": true])
        #expect(engine.ledger == ["a"])
        #expect(engine.restoreAll())
        #expect(store.state == ["a": true, "b": true])
        #expect(engine.ledger.isEmpty)
    }

    @Test func neverTurnsOnWhatTheUserTurnedOff() {
        let store = FakeStore([("a", false, []), ("b", true, [])])
        let engine = engine(store)
        engine.apply(hidden: ["a", "b"])
        #expect(engine.ledger == ["b"])
        #expect(engine.restoreAll())
        #expect(store.state == ["a": false, "b": true])
    }

    @Test func aNewProcessRecoversAfterACrash() {
        let store = FakeStore([("a", true, []), ("b", true, [])])
        engine(store).apply(hidden: ["a", "b"])
        let next = engine(store)
        next.apply(hidden: ["b"])
        #expect(store.state == ["a": true, "b": false])
    }

    @Test func keepsOtherFieldsAndHelpers() throws {
        let store = FakeStore([("a", true, ["a.helper"])])
        let engine = engine(store)
        engine.apply(hidden: ["a.helper"])
        #expect(store.state == ["a": false])
        let raw = try PropertyListSerialization.propertyList(from: store.data, format: nil) as! [Any]
        #expect((raw[1] as! [String: Any])["extra"] as? String == "keep-a")
    }

    @Test func leavesAppleAndItselfAlone() {
        let store = FakeStore([("com.apple.x", true, []), ("own.app", true, [])])
        let engine = engine(store)
        let outcome = engine.apply(hidden: ["com.apple.x", "own.app"])
        #expect(!outcome.wrote && store.writes == 0)
    }

    @Test func keepsAnEntryMacOSAddsMeanwhile() {
        let store = FakeStore([("a", true, [])])
        store.beforeSecondRead = { store.data = FakeStore.encode([("a", true, []), ("new", true, [])]) }
        engine(store).apply(hidden: ["a"])
        #expect(store.state == ["a": false, "new": true])
    }

    @Test func neverWritesAnUnknownFormat() {
        let store = FakeStore([])
        store.data = try! PropertyListSerialization.data(
            fromPropertyList: [["bundle": ["_0": "a"]], ["isAllowed": 1]], format: .binary, options: 0)
        // An integer is not the Boolean MenuBarAgent writes.
        let engine = engine(store)
        #expect(engine.apply(hidden: ["a"]).status == .unsupported)
        #expect(store.writes == 0)
    }

    let tool = "file:///private/tmp/probe"

    @Test func hidesAnAppWhoseEntryDoesNotListItself() {
        // macOS first recorded the app through a tool run from its terminal, which leaves the app itself out.
        let store = FakeStore([("a", false, []), ("b", true, [])])
        store.itemsComeFromTools(of: "a", at: [tool])
        let engine = engine(store)
        #expect(engine.apply(hidden: ["a"]).status == .ready)
        #expect(store.writes == 1 && store.lists("a"))
        #expect(store.state == ["a": false, "b": true])
        // The switch was already off; TidyBar has nothing of its own to turn back on.
        #expect(engine.ledger.isEmpty)
    }

    @Test func listsTheAppAgainOnceMacOSDropsIt() {
        let store = FakeStore([("a", true, []), ("b", true, [])])
        let engine = engine(store)
        engine.apply(hidden: ["a", "b"])
        store.itemsComeFromTools(of: "a", at: [tool])
        let outcome = engine.apply(hidden: ["a", "b"])
        #expect(outcome.status == .ready && outcome.wrote)
        #expect(store.lists("a") && store.state == ["a": false, "b": false])
        #expect(engine.ledger == ["a", "b"])
    }

    @Test func showsTheAppItListedAgain() {
        let store = FakeStore([("a", true, []), ("b", true, [])])
        let engine = engine(store)
        engine.apply(hidden: ["a", "b"])
        store.itemsComeFromTools(of: "a", at: [tool])
        #expect(engine.restoreAll())
        #expect(store.state == ["a": true, "b": true])
        #expect(store.lists("a"))
        #expect(engine.ledger.isEmpty)
    }

    @Test func givesUpOnAnAppMacOSKeepsUnlisting() {
        let store = FakeStore([("a", false, [])])
        store.itemsComeFromTools(of: "a", at: [tool])
        // An answer to every write that drops the line again must not turn into a ping-pong.
        store.afterWrite = { store.itemsComeFromTools(of: "a", at: [tool]) }
        let engine = engine(store)
        for _ in 0...SwitchEngine.listAgainLimit { engine.apply(hidden: ["a"]) }
        #expect(store.writes == SwitchEngine.listAgainLimit)
        #expect(engine.apply(hidden: ["a"]).status == .ready)
    }

    @Test func settingsWinsOnlyWhileTheUserIsThere() {
        let store = FakeStore([("a", true, [])])
        let engine = engine(store)
        engine.apply(hidden: ["a"])
        store.data = FakeStore.encode([("a", true, [])])
        #expect(engine.apply(hidden: ["a"]).released.isEmpty)
        #expect(store.state == ["a": false])
        store.data = FakeStore.encode([("a", true, [])])
        #expect(engine.apply(hidden: ["a"], userIsInSettings: true).released == ["a"])
        #expect(store.state == ["a": true])
    }

    @Test func remembersAnEntryThatDisappears() {
        let store = FakeStore([("a", true, [])])
        let engine = engine(store)
        engine.apply(hidden: ["a"])
        store.data = FakeStore.encode([])
        engine.apply(hidden: [])
        #expect(engine.ledger == ["a"])
        store.data = FakeStore.encode([("a", false, [])])
        #expect(engine.restoreAll())
        #expect(store.state == ["a": true])
    }

    @Test func reportsMissingAccess() {
        let store = FakeStore([])
        store.error = .needsAccess
        #expect(engine(store).apply(hidden: ["a"]).status == .needsAccess)
    }
}

struct ConfigTests {
    @Test func survivesUnknownAndBrokenKeys() throws {
        var config = Config()
        config.rehideSeconds = 42
        config.activeProfile.move("x", to: .alwaysHidden)
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(config)) as! [String: Any]
        json["revealStyle"] = "from-the-future"
        json["unknown"] = 1
        json["symbol"] = nil
        let decoded = Config.decode(try JSONSerialization.data(withJSONObject: json))
        #expect(decoded.rehideSeconds == 42)
        #expect(decoded.revealStyle == .panel)
        #expect(decoded.activeProfile.section(of: "x") == .alwaysHidden)
        #expect(Config.decode(nil).profiles.count == 1)
    }

    @Test func rules() {
        var config = Config()
        let night = Profile(name: "Gece")
        config.profiles.append(night)
        config.rules = [Rule(condition: .time(start: 22 * 60, end: 7 * 60), profileID: night.id)]
        #expect(config.ruleProfile(in: SystemState(minuteOfDay: 23 * 60)) == night.id)
        #expect(config.ruleProfile(in: SystemState(minuteOfDay: 6 * 60)) == night.id)
        #expect(config.ruleProfile(in: SystemState(minuteOfDay: 12 * 60)) == nil)
        #expect(Condition.batteryBelow(20).holds(in: SystemState(onBattery: true, batteryLevel: 10)))
        #expect(!Condition.batteryBelow(20).holds(in: SystemState(onBattery: false, batteryLevel: 10)))
    }

    @Test func ordering() {
        var config = Config()
        config.order = ["c", "a"]
        #expect(config.sorted(["a", "b", "c"], name: { $0 }) == ["c", "a", "b"])
    }
}

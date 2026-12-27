import Foundation

public enum Section: String, Codable, CaseIterable, Sendable {
    case visible, hidden, alwaysHidden
}

public struct Profile: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var hidden: Set<String>
    public var alwaysHidden: Set<String>

    public init(id: UUID = UUID(), name: String, hidden: Set<String> = [], alwaysHidden: Set<String> = []) {
        self.id = id
        self.name = name
        self.hidden = hidden
        self.alwaysHidden = alwaysHidden
    }

    public func section(of app: String) -> Section {
        if alwaysHidden.contains(app) { return .alwaysHidden }
        return hidden.contains(app) ? .hidden : .visible
    }

    public mutating func move(_ app: String, to section: Section) {
        hidden.remove(app)
        alwaysHidden.remove(app)
        switch section {
        case .visible: break
        case .hidden: hidden.insert(app)
        case .alwaysHidden: alwaysHidden.insert(app)
        }
    }
}

public struct PanelGroup: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var members: Set<String>

    public init(id: UUID = UUID(), name: String, members: Set<String> = []) {
        self.id = id
        self.name = name
        self.members = members
    }
}

public enum Condition: Codable, Equatable, Sendable {
    case onBattery
    case batteryBelow(Int)
    case externalDisplay
    case appRunning(String)
    /// Minutes after midnight. An end before the start runs past midnight.
    case time(start: Int, end: Int)
}

public struct SystemState: Equatable, Sendable {
    public var onBattery: Bool
    public var batteryLevel: Int?
    public var hasExternalDisplay: Bool
    public var runningApps: Set<String>
    public var minuteOfDay: Int

    public init(
        onBattery: Bool = false, batteryLevel: Int? = nil, hasExternalDisplay: Bool = false,
        runningApps: Set<String> = [], minuteOfDay: Int = 0
    ) {
        self.onBattery = onBattery
        self.batteryLevel = batteryLevel
        self.hasExternalDisplay = hasExternalDisplay
        self.runningApps = runningApps
        self.minuteOfDay = minuteOfDay
    }
}

extension Condition {
    public func holds(in state: SystemState) -> Bool {
        switch self {
        case .onBattery: return state.onBattery
        case .batteryBelow(let limit): return state.onBattery && (state.batteryLevel ?? 100) < limit
        case .externalDisplay: return state.hasExternalDisplay
        case .appRunning(let id): return state.runningApps.contains(id)
        case .time(let start, let end):
            let now = state.minuteOfDay
            return start <= end ? (now >= start && now < end) : (now >= start || now < end)
        }
    }
}

public struct Rule: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var condition: Condition
    public var profileID: UUID
    public var isEnabled: Bool

    public init(id: UUID = UUID(), condition: Condition, profileID: UUID, isEnabled: Bool = true) {
        self.id = id
        self.condition = condition
        self.profileID = profileID
        self.isEnabled = isEnabled
    }
}

public struct KeyCombo: Codable, Equatable, Hashable, Sendable {
    public var keyCode: UInt32
    /// Carbon modifier flags.
    public var modifiers: UInt32
    public var label: String

    public init(keyCode: UInt32, modifiers: UInt32, label: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.label = label
    }
}

public enum HotKeyAction: String, Codable, CaseIterable, Sendable {
    case toggleHidden, toggleAlwaysHidden, search, nextProfile, toggleAutoRehide
}

public struct RGBA: Codable, Equatable, Sendable {
    public var r, g, b, a: Double
    public init(_ r: Double, _ g: Double, _ b: Double, _ a: Double) {
        (self.r, self.g, self.b, self.a) = (r, g, b, a)
    }
}

public enum BarFill: String, Codable, CaseIterable, Sendable { case none, solid, gradient }
public enum BarShape: String, Codable, CaseIterable, Sendable { case full, rounded, split }

public struct BarStyle: Codable, Equatable, Sendable {
    public var fill: BarFill = .none
    public var color = RGBA(0.2, 0.45, 0.95, 0.35)
    public var secondColor = RGBA(0.6, 0.3, 0.9, 0.35)
    public var shape: BarShape = .full
    public var border = false
    public var borderColor = RGBA(1, 1, 1, 0.35)
    public var shadow = false
    public init() {}

    public var isPlain: Bool { fill == .none && !border && !shadow }
}

public enum RevealStyle: String, Codable, CaseIterable, Sendable { case panel, menuBar }
public enum RehideMode: String, Codable, CaseIterable, Sendable { case never, timer, focusChange }

public struct Config: Codable, Equatable, Sendable {
    public var profiles: [Profile]
    public var activeProfileID: UUID
    public var order: [String] = []
    public var groups: [PanelGroup] = []
    public var rules: [Rule] = []

    public var revealStyle: RevealStyle = .panel
    public var showOnHover = false
    public var showOnEmptyClick = false
    public var showOnScroll = false
    public var rehide: RehideMode = .timer
    public var rehideSeconds: Double = 10
    public var hideNewApps = false
    public var knownApps: Set<String> = []

    public var hotKeys: [String: KeyCombo] = [:]
    public var appHotKeys: [String: KeyCombo] = [:]

    public var lightStyle = BarStyle()
    public var darkStyle = BarStyle()
    public var sameStyleForDark = true
    public var roundedScreenCorners = false
    /// Widths of the blank spacer items, in points.
    public var spacers: [Double] = []
    public var symbol = "ellipsis.circle"

    public init() {
        let profile = Profile(name: Bundle.main.localizedString(forKey: "Varsayılan", value: nil, table: nil))
        profiles = [profile]
        activeProfileID = profile.id
    }

    public var activeProfile: Profile {
        get { profiles.first { $0.id == activeProfileID } ?? profiles[0] }
        set {
            guard let index = profiles.firstIndex(where: { $0.id == newValue.id }) else { return }
            profiles[index] = newValue
        }
    }

    /// The profile of the first enabled rule that holds, or nil when none does.
    public func ruleProfile(in state: SystemState) -> UUID? {
        rules.first { rule in
            rule.isEnabled && rule.condition.holds(in: state) && profiles.contains { $0.id == rule.profileID }
        }?.profileID
    }

    /// Known apps first in the saved order, the rest by name.
    public func sorted(_ apps: [String], name: (String) -> String) -> [String] {
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        return apps.sorted { a, b in
            let (x, y) = (rank[a] ?? .max, rank[b] ?? .max)
            if x != y { return x < y }
            return name(a).localizedCaseInsensitiveCompare(name(b)) == .orderedAscending
        }
    }

    // MARK: - Storage

    /// Reads saved settings over the defaults, one key at a time, so settings written by an
    /// older or newer version never reset the whole file.
    public static func decode(_ data: Data?) -> Config {
        let base = Config()
        guard let data,
            let saved = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            let baseData = try? JSONEncoder().encode(base),
            var merged = (try? JSONSerialization.jsonObject(with: baseData)) as? [String: Any]
        else { return base }
        var result = base
        for key in saved.keys.sorted() where merged[key] != nil {
            let previous = merged[key]
            merged[key] = saved[key]
            if let trial = try? JSONSerialization.data(withJSONObject: merged),
                let decoded = try? JSONDecoder().decode(Config.self, from: trial)
            {
                result = decoded
            } else {
                merged[key] = previous
            }
        }
        if result.profiles.isEmpty { result.profiles = base.profiles }
        if !result.profiles.contains(where: { $0.id == result.activeProfileID }) {
            result.activeProfileID = result.profiles[0].id
        }
        return result
    }
}

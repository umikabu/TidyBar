import Foundation

/// The Turkish text is the key; `Resources/en.lproj` has the English. SwiftUI looks up plain
/// literals by itself, so this is only for text that passes through a `String`.
func L(_ key: String) -> String { Bundle.main.localizedString(forKey: key, value: nil, table: nil) }
func L(_ key: String, _ values: CVarArg...) -> String { String(format: L(key), arguments: values) }

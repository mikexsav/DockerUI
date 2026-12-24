import Foundation

/// Resolve app strings for SwiftUI, AppKit and background tasks alike.
nonisolated func L(_ key: String, _ arguments: String...) -> String {
    let value = Bundle.main.localizedString(forKey: key, value: nil, table: nil)
    return arguments.isEmpty ? value : String(format: value, arguments: arguments)
}

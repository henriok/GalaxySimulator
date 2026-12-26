import Foundation

/// Localize a runtime key (custom view parameters and persisted display prose).
/// Identifiers, seeds and source data must never pass through this function.
func localized(_ key: String) -> String {
    Bundle.main.localizedString(forKey: key, value: key, table: "Localizable")
}

import Foundation

/// Parsing for the editor's numeric fields.
///
/// They're bound to strings rather than to `Double?`/`Int?` directly: SwiftUI's
/// number-formatted fields can't represent "the user cleared this", so a blank
/// field would either snap back to the old value or land as 0. Going through
/// text keeps "empty means no target" expressible.
public enum GoalNumberField {
    /// Empty or unparseable text means no value, not zero. Accepts a comma
    /// decimal separator, which is what a European keyboard offers.
    public static func double(from text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard !trimmed.isEmpty, let value = Double(trimmed), value.isFinite, value > 0 else { return nil }
        return value
    }

    public static func int(from text: String) -> Int? {
        guard let value = double(from: text),
              let rounded = Int(exactly: value.rounded()), rounded > 0 else { return nil }
        return rounded
    }

    /// Renders a stored value back into the field, dropping a pointless ".0".
    public static func text(from value: Double?) -> String {
        guard let value, value.isFinite else { return "" }
        if let whole = Int(exactly: value) { return String(whole) }
        return String(value)
    }

    public static func text(from value: Int?) -> String {
        value.map(String.init) ?? ""
    }
}

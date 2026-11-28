import Foundation

public enum AnswerText {
    /// The longest answer the host keeps (the writing screen allows no more): every answer travels in every
    /// snapshot, so one phone must not be able to grow them without bound.
    public static let maxLength = 60

    /// `s` cut to `maxLength` characters.
    public static func clamped(_ s: String) -> String {
        s.count > maxLength ? String(s.prefix(maxLength)) : s
    }

    /// True when the text is empty after trimming whitespace and newlines.
    public static func isBlank(_ s: String) -> Bool {
        s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public enum Presence: String, Codable, Sendable { case present, away, left, removed }

public struct Player: Codable, Sendable, Equatable {
    public var id: PlayerID
    public var name: String
    public var presence: Presence

    /// The longest name the host keeps (the name screen allows no more).
    public static let maxNameLength = 20

    /// `name` trimmed and cut to `maxNameLength` characters.
    public static func clampedName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > maxNameLength else { return trimmed }
        return String(trimmed.prefix(maxNameLength)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public init(id: PlayerID, name: String, presence: Presence) {
        self.id = id
        self.name = name
        self.presence = presence
    }
}

public extension Presence {
    /// Present or away: still part of the game.
    var isActive: Bool { self == .present || self == .away }
}

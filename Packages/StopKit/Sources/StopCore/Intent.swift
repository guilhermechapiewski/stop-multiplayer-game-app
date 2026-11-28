public enum Intent: Codable, Sendable, Equatable {
    case join(name: String), leave, removePlayer(PlayerID)
    case updateSettings(GameSettings)                                // lobby only
    case updateRoundSettings(stopsRequired: Int, allowGiveUp: Bool, silentScoring: Bool)  // lobby or roundResults
    case startGame, nextRound, endGame, forceEndRound, continueToScoring
    /// `round` is the round the player was writing in: the host rejects a STOP that arrives in another round
    /// (one queued while disconnected) as `.staleRound`. Builds before it existed send none, and it then isn't
    /// checked.
    case stop(round: Int? = nil, answers: [String]), giveUp(round: Int? = nil, answers: [String])
    case submitAnswers(round: Int, answers: [String])
    case setScore(round: Int, category: Int, points: Int, player: PlayerID)
    case nextCategory(round: Int, category: Int)                     // host, completed scoring category
    case previousCategory(round: Int, category: Int)                 // host, scoring category > 0 or results
    case rerollLetter(round: Int, letter: String)                    // host, letter reveal or countdown
}

import StopCore

/// What the scoring screen shows for the open category, as seen by `viewer`.
struct ScoringPresentation: Equatable {
    struct Row: Equatable, Identifiable {
        let playerID: PlayerID
        let name: String
        /// "—" when blank or missing.
        let answer: String
        /// Blank (whitespace only) or missing: fixed at 0.
        let isBlank: Bool
        let score: Int?
        let presence: Presence
        /// Read-aloud scoring: another player's answer that stays hidden until they score it ("" in `answer`).
        var isHidden = false

        var id: PlayerID { playerID }
    }

    let categoryName: String
    let categoryIndex: Int
    let total: Int
    /// The round's participants, in join order.
    let rows: [Row]
    let myScore: Int?
    let myAnswerIsBlank: Bool
    /// Read-aloud scoring (the default): answers show as their players score them.
    let isReadAloud: Bool
    /// Away or left participants the host may still score for (empty for everyone but the host).
    let canHostScore: Set<PlayerID>
    /// Every active participant has a score; picks stay editable until the host moves on.
    let isCompleted: Bool
    /// The open category is the round's last: moving on shows the results.
    let isLastCategory: Bool
    /// The viewer is the host, who moves everyone on to the next category.
    let showsAdvanceButton: Bool
    /// The host's display name, for "Waiting for Gui to continue…".
    let hostName: String

    /// The host can move on now.
    var canAdvance: Bool { showsAdvanceButton && isCompleted }

    /// The host can go back to the category before, to review or correct it (any time, complete or not).
    var showsPreviousButton: Bool { showsAdvanceButton && categoryIndex > 0 }

    static let blankAnswer = "—"

    init(state: GameState, viewer: PlayerID) {
        let round = state.currentRound
        let index: Int
        if case .scoring(let category, let completed) = state.phase {
            index = category
            isCompleted = completed
        } else {
            index = 0
            isCompleted = false
        }
        let categories = state.settings.categories
        categoryIndex = index
        categoryName = categories.indices.contains(index) ? categories[index] : ""
        total = categories.count
        isLastCategory = index == categories.count - 1
        showsAdvanceButton = viewer == state.hostID

        let names = state.displayNames
        hostName = names[state.hostID] ?? state.player(state.hostID)?.name ?? ""
        let participants = Set(round?.participants ?? [])
        func answer(_ id: PlayerID) -> String? {
            guard let answers = round?.answers[id], answers.indices.contains(index) else { return nil }
            return answers[index]
        }
        func isBlank(_ id: PlayerID) -> Bool { answer(id).map(AnswerText.isBlank) ?? true }
        func score(_ id: PlayerID) -> Int? {
            guard let scores = round?.scores[id], scores.indices.contains(index) else { return nil }
            return scores[index]
        }
        isReadAloud = !state.settings.silentScoring
        // The host's snapshot withholds unscored answers (`GameState.redacted(for:)`); a nil score means hidden,
        // except that the host sees the players it may score for (away or gone).
        let readAloud = isReadAloud
        let viewerIsHost = viewer == state.hostID
        rows = state.players.filter { participants.contains($0.id) }.map { player in
            let points = score(player.id)
            let shownToHost = viewerIsHost && player.presence != .present
            if readAloud, player.id != viewer, points == nil, !shownToHost {
                return Row(playerID: player.id, name: names[player.id] ?? player.name, answer: "", isBlank: false,
                           score: nil, presence: player.presence, isHidden: true)
            }
            let blank = isBlank(player.id)
            return Row(playerID: player.id, name: names[player.id] ?? player.name,
                       answer: blank ? Self.blankAnswer : answer(player.id) ?? "", isBlank: blank,
                       score: points, presence: player.presence)
        }
        myScore = participants.contains(viewer) ? score(viewer) : nil
        myAnswerIsBlank = isBlank(viewer)
        canHostScore = viewer == state.hostID
            ? Set(rows.filter { [.away, .left].contains($0.presence) && $0.score == nil && $0.playerID != viewer }
                .map(\.playerID))
            : []
    }
}

extension ScoringPresentation {
    /// Most names "Waiting for…" lists before it shortens to "Ana, Bia and 7 more".
    static let waitingNameLimit = 3

    /// Who the "Waiting for…" line names: everyone when they fit; otherwise the first two and how many more.
    /// A full room would otherwise cut the line off mid-list and hide who's still scoring.
    static func waiting(_ names: [String]) -> (names: [String], more: Int) {
        names.count <= waitingNameLimit ? (names, 0) : (Array(names.prefix(2)), names.count - 2)
    }
}

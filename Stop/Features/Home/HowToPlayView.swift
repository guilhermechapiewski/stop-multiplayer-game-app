import SwiftUI

/// The rules of the game, in the order a round goes. Each text is a key in `Localizable.xcstrings`.
enum HowToPlay {
    struct Step: Identifiable, Equatable {
        let systemImage: String
        let title: String
        let text: String
        var id: String { title }
    }

    struct Points: Identifiable, Equatable {
        let value: Int
        let text: String
        var id: Int { value }
    }

    static let intro = "Stop is the classic pen-and-paper word game, on your phones. It’s played together: you need at least 2 players in the same room."

    static let steps = [
        Step(systemImage: "person.3.fill", title: "Get together",
             text: "One player taps Host a game and picks the categories. Everyone else taps Join a game and picks it from the list. Every phone needs Wi‑Fi turned on."),
        Step(systemImage: "dice.fill", title: "Get a letter",
             text: "The host starts the round. A letter comes up, then a 3-2-1 countdown. Letters don’t repeat until all 26 have come up."),
        Step(systemImage: "pencil.line", title: "Write fast",
             text: "Write one word that starts with the letter for each category."),
        Step(systemImage: "hand.raised.fill", title: "Call STOP",
             text: "Filled in every category? Tap STOP. Once enough players have stopped, every phone locks and nobody can write any more."),
        Step(systemImage: "checkmark.seal.fill", title: "Score together",
             text: "One category at a time, read your answer out loud and give it its points. The group decides what counts; the app never judges."),
        Step(systemImage: "trophy.fill", title: "Play again",
             text: "See the round ranking and the totals, then play another round with a new letter. When the host ends the game, the highest total wins."),
    ]

    static let pointsTitle = "Points"
    static let points = [
        Points(value: 10, text: "An answer nobody else wrote."),
        Points(value: 5, text: "An answer someone else wrote too."),
        Points(value: 0, text: "Left blank, or not accepted by the group."),
    ]

    static let hostTitle = "The host decides"
    static let hostChoices = [
        "How many players must call STOP to end a round.",
        "Whether players can give up on a hard letter and hand in blank answers.",
        "Whether answers are read out loud or all shown at once (silent mode).",
        "To draw a new letter before the countdown ends.",
    ]

    /// Every text on the screen (for the localization test).
    static var allKeys: [String] {
        [intro, pointsTitle, hostTitle] + steps.flatMap { [$0.title, $0.text] } + points.map(\.text) + hostChoices
    }
}

/// "How to play": the rules, opened from Home.
struct HowToPlayView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                    Text(LocalizedStringKey(HowToPlay.intro))
                        .font(Theme.Typography.body)
                        .foregroundStyle(Theme.secondaryText)
                    stepsCard
                    pointsCard
                    hostCard
                }
                .padding(.horizontal, Theme.Spacing.m)
                .padding(.vertical, Theme.Spacing.m)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.background)
            .navigationTitle(Text("How to play", comment: "Home button and title of the screen that explains the rules."))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("howToPlayDone")
                }
            }
        }
    }

    private var stepsCard: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            ForEach(Array(HowToPlay.steps.enumerated()), id: \.element.id) { index, step in
                HStack(alignment: .top, spacing: Theme.Spacing.m) {
                    Image(systemName: step.systemImage)
                        .font(.system(.title3, weight: .bold))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 34)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "\(index + 1). \(String(localized: String.LocalizationValue(step.title)))")
                        Text(LocalizedStringKey(step.text))
                            .font(Theme.Typography.body)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .font(Theme.Typography.headline)
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(Theme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .pieceCard()
        .accessibilityIdentifier("howToPlaySteps")
    }

    private var pointsCard: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            Text(LocalizedStringKey(HowToPlay.pointsTitle))
                .font(Theme.Typography.headline)
                .foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
            ForEach(HowToPlay.points) { points in
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.m) {
                    Text(verbatim: "\(points.value)")
                        .font(Theme.Typography.title)
                        .foregroundStyle(Theme.accent)
                        .monospacedDigit()
                        .frame(width: 44, alignment: .trailing)
                    Text(LocalizedStringKey(points.text))
                        .font(Theme.Typography.body)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(Theme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .pieceCard()
    }

    private var hostCard: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text(LocalizedStringKey(HowToPlay.hostTitle))
                .font(Theme.Typography.headline)
                .foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
            ForEach(HowToPlay.hostChoices, id: \.self) { choice in
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.s) {
                    Text(verbatim: "•").foregroundStyle(Theme.accent).accessibilityHidden(true)
                    Text(LocalizedStringKey(choice))
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(Theme.Typography.body)
            }
        }
        .padding(Theme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .pieceCard()
    }
}

#Preview {
    HowToPlayView()
}

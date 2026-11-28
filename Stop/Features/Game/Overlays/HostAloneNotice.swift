import StopCore
import SwiftUI

/// Shown to the host when every other player has been away for a while: either they all left the app, or this
/// phone lost its own connection, which looks exactly the same from here. Says so, and where to look.
struct HostAloneNotice: View {
    /// How long everyone must have been away before the notice shows (a short blip never does).
    static let grace: Duration = .seconds(5)

    /// Whether the host is on its own: there are other players still in the game and all of them are away.
    nonisolated static func applies(to state: GameState?, isHost: Bool) -> Bool {
        guard isHost, let state, state.phase != .gameOver else { return false }
        let others = state.activePlayers.filter { $0.id != state.hostID }
        return !others.isEmpty && others.allSatisfy { $0.presence == .away }
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let isCompact = HostAwayOverlay.bannerIsCompact(at: dynamicTypeSize)
        HStack(alignment: isCompact ? .center : .top, spacing: Theme.Spacing.s) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            if isCompact {
                Text("Nobody is connected").font(.system(.headline, design: .rounded, weight: .heavy))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityValue(Text("If your friends are still playing, check that Wi‑Fi is on on this phone."))
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Nobody is connected").font(.system(.headline, design: .rounded, weight: .heavy))
                        .foregroundStyle(Theme.text)
                    Text("If your friends are still playing, check that Wi‑Fi is on on this phone.")
                        .font(Theme.Typography.caption).foregroundStyle(Theme.secondaryText)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .combine)
        .padding(isCompact ? Theme.Spacing.s + 4 : Theme.Spacing.m)
        .pieceCard()
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.top, Theme.Spacing.s)
        .padding(.bottom, Theme.Stroke.depth)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityIdentifier("hostAloneNotice")
    }
}

#Preview("Host alone") {
    HostAloneNotice()
}

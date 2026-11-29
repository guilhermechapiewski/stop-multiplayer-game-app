import XCTest

/// A full room: ten players (the host and nine `-mockBots` bots, some with long names), as at a party. Plays
/// two rounds and keeps a screenshot of every screen, so crowded layouts can be checked by eye.
final class FullRoomUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    func testTenPlayerGame() {
        let app = launchApp(UITest.mockGame + ["-mockBots", "9"])
        let game = GameSteps(app: app, test: self)

        waitUntilEnabled(app.buttons["startGameButton"], timeout: UITest.longTimeout)
        waitFor(app.descendants(matching: .any).matching(identifier: "playerChip").element(boundBy: 9))
        XCTAssertEqual(game.lobbyPlayers.count, 10)
        attachScreenshot(app, "01-lobby")
        app.swipeUp()
        attachScreenshot(app, "01b-lobby-scrolled")
        game.startFromLobby()

        for round in 1...2 {
            let count = game.waitForWriting()
            attachScreenshot(app, "r\(round)-02-writing")
            game.type(Array(repeating: "Bento", count: count), closeKeyboard: true)
            game.tapStop(lockingRound: round)
            for category in 0..<count {
                let header = waitFor(game.element("scoringCategory-\(category)"), timeout: UITest.longTimeout)
                if category == 0 { waitUntilGone(game.stopStamp) }
                // Every category opens at the top, with its name in view, wherever the last one was scrolled to.
                waitFor(header, "hittable == true")
                let button = waitUntilEnabled(app.buttons["score-10"])
                if round == 1, category < 2 { attachScreenshot(app, "r1-03-scoring-\(category)-top") }
                button.tap()
                let next = waitUntilEnabled(app.buttons["nextCategoryButton"], timeout: UITest.longTimeout)
                // Read down the answers, as the room does, before moving on.
                app.swipeUp()
                app.swipeUp()
                if round == 1, category < 2 { attachScreenshot(app, "r1-03-scoring-\(category)-bottom") }
                next.tap()
            }
            game.waitForRoundResults(rows: 10)
            attachScreenshot(app, "r\(round)-04-results")
            app.swipeUp()
            attachScreenshot(app, "r\(round)-04b-results-scrolled")
            if round == 1 {
                let next = waitUntilEnabled(app.buttons["nextRoundButton"])
                next.tap()
            }
        }

        game.endGameFromResults()
        XCTAssertEqual(game.element("finalStandings").descendants(matching: .any)
                           .matching(identifier: "standingRow").count, 10)
        attachScreenshot(app, "05-game-over")
        app.swipeUp()
        attachScreenshot(app, "05b-game-over-scrolled")
    }
}

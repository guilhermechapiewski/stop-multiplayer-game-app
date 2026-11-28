import Foundation
import Testing
@testable import Stop

struct HowToPlayTests {
    @Test func coversARoundFromJoiningToTheNextRoundAndThePoints() {
        #expect(HowToPlay.steps.count == 6)
        #expect(HowToPlay.points.map(\.value) == [10, 5, 0])
        #expect(Set(HowToPlay.allKeys).count == HowToPlay.allKeys.count)
    }

    /// Every text has its own Brazilian Portuguese translation (a missing one would show in English).
    @Test func everyTextIsTranslated() throws {
        let path = try #require(Bundle.main.path(forResource: "pt-BR", ofType: "lproj"))
        let portuguese = try #require(Bundle(path: path))
        for key in HowToPlay.allKeys + ["How to play", "Read the rules of the game."] {
            let translated = portuguese.localizedString(forKey: key, value: "<missing>", table: nil)
            #expect(translated != "<missing>" && translated != key, "no pt-BR text for: \(key)")
        }
    }
}

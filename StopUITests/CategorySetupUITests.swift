import XCTest

/// The categories on the New game screen: reordering while the keyboard is up, and deleting and restoring a
/// built-in category.
final class CategorySetupUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func openSetup() -> XCUIApplication {
        let app = launchApp(["-uiTesting", "-playerName", "Gui", "-openRoute", "hostSetup"])
        waitFor(app.buttons["createGameButton"])
        return app
    }

    private func selected(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["selectedCategory-\(name)"]
    }

    private func more(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["moreCategory-\(name)"]
    }

    /// Scrolling up from the category field to drag a category puts the keyboard away; with it up, the focused
    /// field kept pulling the list back to itself, yanking the dragged category away from the finger.
    @MainActor
    func testReorderingAfterTypingACategory() {
        let app = openSetup()
        let field = app.textFields["customCategoryField"]
        for _ in 0..<4 where !field.isHittable { app.swipeUp() }
        waitFor(field, "hittable == true").tap()
        waitFor(app.keyboards.firstMatch)
        app.typeText("Board games")
        app.buttons["addCategoryButton"].tap()
        waitFor(field, "value == 'Add your own category'")
        // Tapping Add keeps the keyboard up, ready for another category.
        XCTAssertTrue(app.keyboards.firstMatch.exists)

        for _ in 0..<6 where !selected("Name", in: app).isHittable { app.swipeDown() }
        waitUntilGone(app.keyboards.firstMatch)
        waitFor(selected("Board games", in: app), "label == '7. Board games'")

        let name = waitFor(selected("Name", in: app), "hittable == true")
        let fruit = waitFor(selected("Fruit", in: app), "hittable == true")
        name.press(forDuration: 1.2, thenDragTo: fruit)
        waitFor(selected("Animal", in: app), "label == '1. Animal'")
        waitFor(selected("Name", in: app), "label != '1. Name'")
        // The list stayed put: the categories are still in view.
        XCTAssertTrue(selected("Animal", in: app).isHittable)
    }

    @MainActor
    func testDeletingAndRestoringABuiltInCategory() {
        let app = openSetup()
        waitFor(selected("Name", in: app), "hittable == true").swipeLeft()
        waitFor(app.buttons["Delete"], "hittable == true").tap()
        waitUntilGone(selected("Name", in: app))
        waitFor(selected("Animal", in: app), "label == '1. Animal'")
        XCTAssertFalse(more("Name", in: app).exists, "Name isn't under More categories either")

        let restore = app.buttons["restoreCategoriesButton"]
        for _ in 0..<6 where !restore.isHittable { app.swipeUp() }
        waitFor(restore, "hittable == true").tap()
        waitUntilGone(restore)
        // Back on offer under More categories, unselected.
        let name = more("Name", in: app)
        for _ in 0..<6 where !name.exists { app.swipeDown() }
        waitFor(name)
        XCTAssertFalse(selected("Name", in: app).exists)
    }
}

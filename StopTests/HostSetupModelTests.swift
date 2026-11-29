import Foundation
import StopCore
import StopSession
import Testing
@testable import Stop

@MainActor
struct HostSetupModelTests {
    let store = InMemoryGameStore()

    func makeModel(language: GameLanguage = .en) async -> HostSetupModel {
        let model = HostSetupModel(store: store, language: language)
        await model.load()
        return model
    }

    @Test func setupStartsWithDefaultsSelected() async {
        let model = await makeModel()
        let defaults = DefaultCategories.list(for: .en)
        #expect(model.available == defaults)
        #expect(model.selected == Array(defaults.prefix(6)))
        #expect(model.stopsRequired == 1)
        #expect(!model.allowGiveUp)
        #expect(model.canCreate)
    }

    @Test func defaultsFollowLanguage() async {
        let model = await makeModel(language: .ptBR)
        #expect(model.selected == Array(DefaultCategories.list(for: .ptBR).prefix(6)))
    }

    // MARK: The last hosted game's categories

    @Test func lastHostedCategoriesArePreselectedInOrder() async {
        await store.saveCustomCategories(["Cartoons"])
        await store.saveLastCategories(["Fruit", "Cartoons", "Name"])
        let model = await makeModel()
        #expect(model.selected == ["Fruit", "Cartoons", "Name"])
        // Only the categories are remembered: the rules start from their defaults.
        #expect(model.stopsRequired == 1)
        #expect(!model.allowGiveUp)
        #expect(model.available == DefaultCategories.list(for: .en) + ["Cartoons"])
    }

    @Test func lastCategoriesNoLongerOfferedAreDropped() async {
        // "Dinosaur" was a custom category since forgotten; "Fruta" is a Portuguese default; "name" differs in case.
        await store.saveLastCategories(["Dinosaur", "Fruta", "name", "Animal", "Animal"])
        let model = await makeModel()
        #expect(model.selected == ["Name", "Animal"])
    }

    @Test func noLastCategoryStillOfferedFallsBackToDefaults() async {
        await store.saveLastCategories(["Fruta", "Dinosaur"])
        let model = await makeModel()
        #expect(model.selected == Array(DefaultCategories.list(for: .en).prefix(6)))
    }

    @Test func fewerThanHalfOfTheLastCategoriesStillOfferedFallsBackToDefaults() async {
        // Only "Animal" of four remembered categories is still on offer: a lone leftover isn't the last game.
        await store.saveLastCategories(["Dinosaur", "Bands", "Fruta", "Animal"])
        let model = await makeModel()
        #expect(model.selected == Array(DefaultCategories.list(for: .en).prefix(6)))
    }

    @Test func halfOfTheLastCategoriesStillOfferedAreKeptInOrder() async {
        await store.saveLastCategories(["Dinosaur", "Fruit", "Bands", "City"])
        let model = await makeModel()
        #expect(model.selected == ["Fruit", "City"])
    }

    @Test func silentModeStartsOffAndReachesTheSettings() async {
        let model = await makeModel()
        #expect(!model.silentScoring)
        #expect(!model.settings().silentScoring)
        model.silentScoring = true
        #expect(model.settings().silentScoring)
    }

    @Test func choicesMadeBeforeLoadingAreKept() async {
        await store.saveLastCategories(["Fruit"])
        let model = HostSetupModel(store: store, language: .en)
        model.toggle("Job")
        await model.load()
        #expect(model.selected == Array(DefaultCategories.list(for: .en).prefix(6)) + ["Job"])
    }

    @Test func customCategoryPersistedAndSelected() async {
        let model = await makeModel()

        await model.addCustom("  Cartoons  ")

        #expect(model.available.last == "Cartoons")
        #expect(model.selected.last == "Cartoons")
        #expect(model.isCustom("Cartoons"))
        #expect(await store.loadCustomCategories() == ["Cartoons"])

        let reopened = await makeModel()
        #expect(reopened.available.contains("Cartoons"))
        #expect(!reopened.selected.contains("Cartoons"))
    }

    @Test func addingExistingCategorySelectsItWithoutDuplicating() async {
        let model = await makeModel()
        model.toggle("Animal")
        #expect(!model.selected.contains("Animal"))

        await model.addCustom("animal")
        await model.addCustom("   ")

        #expect(model.available.filter { $0.lowercased() == "animal" }.count == 1)
        #expect(model.selected.contains("Animal"))
        #expect(await store.loadCustomCategories().isEmpty)
    }

    @Test func addingBeforeLoadKeepsRememberedCategories() async {
        await store.saveCustomCategories(["Cartoons"])
        let model = HostSetupModel(store: store, language: .en)

        await model.addCustom("Bands")
        await model.load()

        #expect(model.available.suffix(2) == ["Cartoons", "Bands"])
        #expect(model.selected.last == "Bands")
        #expect(await store.loadCustomCategories() == ["Cartoons", "Bands"])
    }

    @Test func longNamesAreCutAndTrimmed() async {
        let model = await makeModel()
        await model.addCustom("  " + String(repeating: "a", count: 29) + " tail")
        #expect(model.selected.last == String(repeating: "a", count: 29))
    }

    @Test func deletingCustomCategoryForgetsIt() async {
        let model = await makeModel()
        await model.addCustom("Cartoons")

        await model.delete("Cartoons")

        #expect(!model.available.contains("Cartoons"))
        #expect(!model.selected.contains("Cartoons"))
        #expect(await store.loadCustomCategories().isEmpty)
    }

    @Test func deletingBeforeLoadKeepsOtherRememberedCategories() async {
        await store.saveCustomCategories(["Cartoons", "Bands"])
        let model = HostSetupModel(store: store, language: .en)

        await model.delete("Cartoons")

        #expect(model.isCustom("Bands"))
        #expect(!model.available.contains("Cartoons"))
        #expect(await store.loadCustomCategories() == ["Bands"])
    }

    // MARK: Deleting built-in categories

    @Test func deletingBuiltInCategoryHidesItForFutureGames() async {
        let model = await makeModel()
        #expect(model.selected.contains("Name"))

        await model.delete("Name")

        #expect(!model.available.contains("Name"))
        #expect(!model.selected.contains("Name"))
        #expect(model.hasHiddenBuiltIns)
        #expect(await store.loadHiddenCategories() == ["Name"])
        #expect(await store.loadCustomCategories().isEmpty)

        let reopened = await makeModel()
        #expect(!reopened.available.contains("Name"))
        #expect(!reopened.selected.contains("Name"))
        // The default selection fills up from the built-ins still on offer.
        let visible = DefaultCategories.list(for: .en).filter { $0 != "Name" }
        #expect(reopened.selected == Array(visible.prefix(6)))
    }

    @Test func deletingCustomCategoryThroughDeleteForgetsIt() async {
        let model = await makeModel()
        await model.addCustom("Cartoons")
        await model.delete("Cartoons")
        #expect(!model.available.contains("Cartoons"))
        #expect(await store.loadCustomCategories().isEmpty)
        #expect(await store.loadHiddenCategories().isEmpty)
        #expect(!model.hasHiddenBuiltIns)
    }

    @Test func restoringBuiltInsBringsThemBackUnselected() async {
        let model = await makeModel()
        await model.delete("Name")
        await model.delete("Job")

        await model.restoreBuiltIns()

        #expect(Array(model.available.prefix(DefaultCategories.list(for: .en).count)) == DefaultCategories.list(for: .en))
        #expect(!model.selected.contains("Name"))
        #expect(!model.hasHiddenBuiltIns)
        #expect(await store.loadHiddenCategories().isEmpty)
    }

    @Test func addingTheNameOfADeletedBuiltInBringsItBack() async {
        let model = await makeModel()
        await model.delete("Animal")

        await model.addCustom("animal")

        #expect(model.selected.last == "Animal")
        #expect(!model.isCustom("Animal"))
        #expect(await store.loadHiddenCategories().isEmpty)
        #expect(await store.loadCustomCategories().isEmpty)
    }

    @Test func deletingBeforeLoadKeepsOtherHiddenBuiltIns() async {
        await store.saveHiddenCategories(["Job"])
        let model = HostSetupModel(store: store, language: .en)

        await model.delete("Name")

        #expect(Set(await store.loadHiddenCategories()) == ["Job", "Name"])
        #expect(!model.available.contains("Job"))
    }

    @Test func lastCategoriesSkipDeletedBuiltIns() async {
        await store.saveHiddenCategories(["Fruit"])
        await store.saveLastCategories(["Fruit", "City", "Name"])
        let model = await makeModel()
        #expect(model.selected == ["City", "Name"])
    }

    @Test func toggleAppendsAndRemoves() async {
        let model = await makeModel()
        model.toggle("Job")
        #expect(model.selected.last == "Job")
        model.toggle("Name")
        #expect(!model.selected.contains("Name"))
    }

    @Test func cannotCreateWithZeroCategories() async {
        let model = await makeModel()
        for category in model.selected { model.toggle(category) }
        #expect(model.selected.isEmpty)
        #expect(!model.canCreate)
    }

    @Test func moveReordersSelected() async {
        let model = await makeModel()
        model.move(from: IndexSet(integer: 0), to: 3)
        #expect(model.selected.prefix(3) == ["Animal", "Fruit", "Name"])
    }

    @Test func stopsRequiredMinimumOne() async {
        let model = await makeModel()
        model.stopsRequired = 0
        #expect(model.stopsRequired == 1)
        model.stopsRequired = -3
        #expect(model.stopsRequired == 1)
        model.stopsRequired = 3
        #expect(model.stopsRequired == 3)
    }

    @Test func settingsReflectChoices() async {
        let model = await makeModel()
        model.toggle("Job")
        model.stopsRequired = 2
        model.allowGiveUp = true
        let settings = model.settings()
        #expect(settings.categories == Array(DefaultCategories.list(for: .en).prefix(6)) + ["Job"])
        #expect(settings.stopsRequired == 2)
        #expect(settings.allowGiveUp)
    }
}

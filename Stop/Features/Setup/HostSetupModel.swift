import Foundation
import Observation
import StopCore
import StopSession

/// The game options the host picks before creating a game (also used by practice setup): which categories,
/// in what order, how many stops end a round and whether giving up counts.
@MainActor @Observable
final class HostSetupModel {
    /// How many of the built-in categories start selected.
    static let defaultSelectionCount = 6
    /// Longest category name accepted.
    static let maxCategoryLength = 30

    /// Every category on offer: the built-in ones for the language (less those deleted), then the remembered
    /// custom ones.
    private(set) var available: [String]
    /// The categories the game will use, in play order.
    private(set) var selected: [String]
    var stopsRequired = 1 {
        didSet { if stopsRequired < 1 { stopsRequired = 1 } }
    }
    var allowGiveUp = false
    /// Off: read-aloud scoring (answers show as each player scores their own). On: every answer shows at once.
    var silentScoring = false

    @ObservationIgnored private let store: any GameStore
    /// Every built-in category for the language, deleted or not.
    @ObservationIgnored private let builtIns: [String]
    private var custom: [String] = []
    /// Built-in categories deleted on this device.
    private var hidden: [String] = []
    @ObservationIgnored private var isLoaded = false
    /// The player changed the selection: loading must not replace it with the last game's categories.
    @ObservationIgnored private var hasEditedSelection = false

    init(store: any GameStore, language: GameLanguage) {
        self.store = store
        builtIns = DefaultCategories.list(for: language)
        available = builtIns
        selected = Array(builtIns.prefix(Self.defaultSelectionCount))
    }

    /// Adds the custom categories remembered on this device and leaves out the deleted built-in ones, keeping
    /// any added or deleted while they were loading. Unless the selection was already changed, selects the
    /// last hosted game's categories (in their order) that are still on offer; with fewer than half of them
    /// left (none, say), the first built-in categories on offer are selected: a few leftovers aren't the last
    /// game.
    func load() async {
        let saved = await store.loadCustomCategories()
        let savedHidden = await store.loadHiddenCategories()
        let last = await store.loadLastCategories()
        var merged: [String] = []
        for name in saved + custom where !(builtIns + merged).contains(where: { Self.same($0, name) }) {
            merged.append(name)
        }
        custom = merged
        for name in savedHidden where builtIns.contains(name) && !hidden.contains(name) { hidden.append(name) }
        isLoaded = true
        rebuildAvailable()
        guard !hasEditedSelection else { return }
        var distinctLast: [String] = []
        for name in last where !distinctLast.contains(where: { Self.same($0, name) }) { distinctLast.append(name) }
        var remembered: [String] = []
        for name in distinctLast {
            guard let match = available.first(where: { Self.same($0, name) }), !remembered.contains(match) else {
                continue
            }
            remembered.append(match)
        }
        if !remembered.isEmpty, remembered.count * 2 >= distinctLast.count {
            selected = remembered
        } else {
            selected = Array(visibleBuiltIns.prefix(Self.defaultSelectionCount))
        }
    }

    var canCreate: Bool { !selected.isEmpty }

    func isSelected(_ category: String) -> Bool { selected.contains(category) }

    func isCustom(_ category: String) -> Bool { custom.contains(category) }

    /// Selects a category (appending it to the play order) or deselects it.
    func toggle(_ category: String) {
        hasEditedSelection = true
        if let index = selected.firstIndex(of: category) {
            selected.remove(at: index)
        } else if available.contains(category) {
            selected.append(category)
        }
    }

    /// Trims `name`, remembers it for future games and selects it. A name that's already on offer (ignoring
    /// case) just gets selected; the name of a deleted built-in category brings it back.
    func addCustom(_ name: String) async {
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxCategoryLength))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        hasEditedSelection = true
        // Never save over the remembered lists before they have been read.
        if !isLoaded { await load() }
        if let existing = available.first(where: { Self.same($0, trimmed) }) {
            if !isSelected(existing) { selected.append(existing) }
            return
        }
        if let builtIn = hidden.first(where: { Self.same($0, trimmed) }) {
            hidden.removeAll { $0 == builtIn }
            rebuildAvailable()
            selected.append(builtIn)
            await store.saveHiddenCategories(hidden)
            return
        }
        custom.append(trimmed)
        rebuildAvailable()
        selected.append(trimmed)
        await store.saveCustomCategories(custom)
    }

    /// Deletes a category from the setup screen: a custom one is forgotten, a built-in one is hidden on this
    /// device until ``restoreBuiltIns()``.
    func delete(_ name: String) async {
        // Never save over the remembered lists before they have been read (they may hold `name` too).
        if !isLoaded { await load() }
        if let index = custom.firstIndex(of: name) {
            custom.remove(at: index)
            await store.saveCustomCategories(custom)
        } else if builtIns.contains(name), !hidden.contains(name) {
            hidden.append(name)
            await store.saveHiddenCategories(hidden)
        } else {
            return
        }
        if selected.contains(name) {
            hasEditedSelection = true
            selected.removeAll { $0 == name }
        }
        rebuildAvailable()
    }

    /// Some built-in categories were deleted and can be brought back.
    var hasHiddenBuiltIns: Bool { !hidden.isEmpty }

    /// Brings back every deleted built-in category, unselected.
    func restoreBuiltIns() async {
        if !isLoaded { await load() }
        guard !hidden.isEmpty else { return }
        hidden = []
        rebuildAvailable()
        await store.saveHiddenCategories(hidden)
    }

    /// Reorders the selected categories.
    func move(from source: IndexSet, to destination: Int) {
        hasEditedSelection = true
        selected.move(fromOffsets: source, toOffset: destination)
    }

    func settings() -> GameSettings {
        GameSettings(categories: selected, stopsRequired: stopsRequired, allowGiveUp: allowGiveUp,
                     silentScoring: silentScoring)
    }

    private var visibleBuiltIns: [String] { builtIns.filter { !hidden.contains($0) } }

    private func rebuildAvailable() {
        available = visibleBuiltIns + custom
        selected.removeAll { !available.contains($0) }
    }

    private static func same(_ a: String, _ b: String) -> Bool {
        a.compare(b, options: [.caseInsensitive]) == .orderedSame
    }
}

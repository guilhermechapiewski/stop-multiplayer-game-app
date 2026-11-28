import Foundation
import StopCore
import StopNetworking
import StopSession
import Testing
@testable import Stop

/// The player ID lives on the device, not in the files that travel with backups (see `DeviceIdentity`).
@MainActor
struct DeviceIdentityTests {
    let store = InMemoryGameStore()

    func makeModel(_ identity: DeviceIdentity) -> AppModel {
        AppModel(store: store, factory: InMemoryNetwork(), launchArguments: [], identity: identity)
    }

    @Test func firstProfileStoresItsIDOnTheDeviceAndGetsASecret() async throws {
        let identity = DeviceIdentity.inMemory()
        let model = makeModel(identity)
        await model.bootstrap()
        await model.saveName("Gui")
        let profile = try #require(model.profile)
        #expect(identity.load() == profile.playerID)
        #expect(profile.isDeviceBound == true)
        #expect(profile.secret?.isEmpty == false)
        #expect(await store.loadProfile() == profile)
    }

    @Test func profileFromBeforeHandsItsIDToTheDevice() async throws {
        // An install updating from a build that kept the ID only in the profile: nothing changes for it.
        let old = Profile(playerID: UUID(), name: "Gui", soundsEnabled: true)
        await store.saveProfile(old)
        let identity = DeviceIdentity.inMemory()
        let model = makeModel(identity)
        await model.bootstrap()
        let profile = try #require(model.profile)
        #expect(profile.playerID == old.playerID)
        #expect(identity.load() == old.playerID)
        #expect(profile.isDeviceBound == true && profile.secret != nil)
        #expect(await store.loadProfile() == profile)
    }

    @Test func profileRestoredFromAnotherPhoneGetsANewIDAndSecret() async throws {
        // The files say the ID was on a device, and this device has none: they came from a backup or transfer.
        let other = Profile(playerID: UUID(), name: "Gui", soundsEnabled: false, secret: "theirs",
                            isDeviceBound: true)
        await store.saveProfile(other)
        let identity = DeviceIdentity.inMemory()
        let model = makeModel(identity)
        await model.bootstrap()
        let profile = try #require(model.profile)
        #expect(profile.playerID != other.playerID)
        #expect(profile.secret != "theirs" && profile.secret != nil)
        #expect(profile.name == "Gui" && !profile.soundsEnabled)
        #expect(identity.load() == profile.playerID)
        #expect(await store.loadProfile() == profile)
        #expect(model.route == .home)
    }

    @Test func theDevicesIDWinsOverTheProfiles() async throws {
        // Restored onto a phone that already had the app once: its own ID comes back.
        let deviceID = UUID()
        await store.saveProfile(Profile(playerID: UUID(), name: "Gui", soundsEnabled: true, secret: "theirs",
                                        isDeviceBound: true))
        let model = makeModel(.inMemory(deviceID))
        await model.bootstrap()
        #expect(model.profile?.playerID == deviceID)
        #expect(model.profile?.secret != "theirs")
    }

    @Test func sameDeviceKeepsItsIDAndSecretAcrossLaunches() async throws {
        let identity = DeviceIdentity.inMemory()
        let first = makeModel(identity)
        await first.bootstrap()
        await first.saveName("Gui")
        let saved = try #require(first.profile)
        let second = makeModel(identity)
        await second.bootstrap()
        #expect(second.profile == saved)
    }

    @Test func aDeviceThatCannotKeepAnIDKeepsTheProfiles() async throws {
        let restored = Profile(playerID: UUID(), name: "Gui", soundsEnabled: true, secret: "s", isDeviceBound: true)
        await store.saveProfile(restored)
        let model = makeModel(DeviceIdentity(load: { nil }, save: { _ in false }))
        await model.bootstrap()
        #expect(model.profile == restored)
    }

    @Test func reinstallOnTheSamePhoneReusesItsID() async throws {
        let deviceID = UUID()
        let model = makeModel(.inMemory(deviceID))
        await model.bootstrap()
        await model.saveName("Gui")
        #expect(model.profile?.playerID == deviceID)
    }
}

struct HostAloneNoticeTests {
    private func state(_ presences: [Presence], phase: Phase = .writing) -> (GameState, PlayerID) {
        let host = UUID()
        let others = presences.map { Player(id: UUID(), name: "P", presence: $0) }
        let state = GameState(
            gameID: UUID(), hostID: host, version: 1, language: .en,
            settings: GameSettings(categories: ["A"], stopsRequired: 1, allowGiveUp: false),
            players: [Player(id: host, name: "Gui", presence: .present)] + others,
            phase: phase, rounds: [], usedLetters: [])
        return (state, host)
    }

    @Test func appliesOnlyToAHostWhoseOtherPlayersAreAllAway() {
        #expect(HostAloneNotice.applies(to: state([.away, .away]).0, isHost: true))
        #expect(HostAloneNotice.applies(to: state([.away, .left, .removed]).0, isHost: true))
        #expect(!HostAloneNotice.applies(to: state([.away, .present]).0, isHost: true))
        #expect(!HostAloneNotice.applies(to: state([.away, .away]).0, isHost: false))
        // Nobody else in the game (or nobody left in it): nothing to be disconnected from.
        #expect(!HostAloneNotice.applies(to: state([]).0, isHost: true))
        #expect(!HostAloneNotice.applies(to: state([.left]).0, isHost: true))
        #expect(!HostAloneNotice.applies(to: state([.away], phase: .gameOver).0, isHost: true))
        #expect(!HostAloneNotice.applies(to: nil, isHost: true))
    }
}

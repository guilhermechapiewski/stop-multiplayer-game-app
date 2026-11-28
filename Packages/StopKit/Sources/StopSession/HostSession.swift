import Foundation
import Observation
import StopCore
import StopNetworking

/// The authoritative game on the host phone: applies intents through `GameEngine`, drives ticks and presence,
/// broadcasts redacted snapshots and persists every change. Connection handling lives in `+Connections`.
@MainActor @Observable
public final class HostSession {
    /// Authoritative and unredacted.
    public private(set) var state: GameState
    /// The `GameClient` for the host's own UI.
    public let localClient: LocalGameClient
    /// Local network access is denied, so nearby phones can't find or reach this game (the UI points to
    /// Settings). Cleared once browsing works again.
    public internal(set) var isLocalNetworkDenied = false
    /// How long the listener and connections stay up after `shutdown()`, so clients get the final snapshot.
    public static let shutdownGrace: Duration = .seconds(5)

    let factory: any TransportFactory
    let store: any GameStore
    let clock: any Clock<Duration>
    let timing: SessionTiming
    @ObservationIgnored var rng: any RandomNumberGenerator & Sendable
    /// A mock game against bots: its saved `ActiveGameRef` says so (see `ActiveGameRef.isMock`).
    public let isMock: Bool

    @ObservationIgnored var listener: (any Listener)?
    @ObservationIgnored var listenerFailed = false
    /// Started when the listener last failed; with `listenerRestarts`, picks when to restart it.
    @ObservationIgnored var listenerFailedAt: Stopwatch?
    /// Automatic restarts since the last foreground; picks the backoff delay.
    @ObservationIgnored var listenerRestarts = 0
    /// Browses for our own service type only to learn whether local network access is denied: a listener
    /// doesn't reliably report it.
    @ObservationIgnored var permissionBrowser: (any Browser)?
    @ObservationIgnored var advertised: Advertisement?
    @ObservationIgnored var openConnections: [UUID: any Connection] = [:]
    @ObservationIgnored var connectionPlayer: [UUID: PlayerID] = [:]
    @ObservationIgnored var playerConnection: [PlayerID: any Connection] = [:]
    /// Started at each connected player's last message.
    @ObservationIgnored var lastSeen: [PlayerID: Stopwatch] = [:]
    /// Started when a connection was accepted, until it says hello.
    @ObservationIgnored var awaitingHello: [UUID: Stopwatch] = [:]
    /// The secret each player's phone first said hello with. Only in memory: a host that restarts takes the
    /// next hello's word for it.
    @ObservationIgnored var playerSecrets: [PlayerID: String] = [:]
    @ObservationIgnored var intentLogs: [PlayerID: IntentLog] = [:]
    @ObservationIgnored var isShutDown = false
    /// After `shutdown()`: waits out `shutdownGrace`, then closes the transport.
    @ObservationIgnored private var shutdownGraceTimer: Task<Void, Never>?

    @ObservationIgnored private var heartbeatLoop: Task<Void, Never>?
    /// Restarted whenever a change other than a tick moves the phase, so each phase gets full ticks.
    @ObservationIgnored private var tickLoop: Task<Void, Never>?
    @ObservationIgnored private let storeQueue: StoreQueue
    @ObservationIgnored private var stateWriteQueued = false

    public init(state: GameState, factory: any TransportFactory, store: any GameStore, clock: any Clock<Duration>,
                timing: SessionTiming = .standard,
                rng: any RandomNumberGenerator & Sendable = SystemRandomNumberGenerator(), isMock: Bool = false) {
        self.isMock = isMock
        // Restored games: nobody but the host is connected yet.
        var restored = state
        for player in state.players where player.id != state.hostID && player.presence == .present {
            _ = GameEngine.setPresence(.away, for: player.id, in: &restored)
        }
        self.state = restored
        self.factory = factory
        self.store = store
        self.clock = clock
        self.timing = timing
        self.rng = rng
        storeQueue = StoreQueue(store)
        localClient = LocalGameClient(hostID: state.hostID, queue: storeQueue, clock: clock, timing: timing)
        localClient.host = self
    }

    // MARK: Lifecycle

    /// Listener up, advertise, start heartbeat and tick loops, persist the game and `ActiveGameRef(.host)`.
    public func start() {
        guard !isShutDown, listener == nil else { return }
        startListener()
        startPermissionBrowser()
        startLoops()
        let ref = ActiveGameRef(gameID: state.gameID, role: .host, hostName: hostName, isMock: isMock)
        enqueueStore { await $0.saveActiveGame(ref) }
        persist()
        localClient.hostStateDidChange(from: nil)
    }

    /// Scene background: tell everyone, persist, stop the loops (so countdowns pause).
    public func suspend() {
        guard !isShutDown else { return }
        broadcast(.goingAway)
        stopLoops()
        stopPermissionBrowser()
        localClient.flushDraft()
        persist()
    }

    /// Scene foreground: restart the listener, check access again, restart the loops, then resync everyone.
    ///
    /// The listener is always replaced: iOS may take a suspended app's listening socket without the listener
    /// ever reporting a failure, and the game would then look fine but be unreachable. Accepted connections
    /// are not affected.
    public func resume() {
        guard !isShutDown else { return }
        listenerRestarts = 0
        restartListener()
        stopPermissionBrowser()
        startPermissionBrowser()
        lastSeen = lastSeen.mapValues { _ in Stopwatch(clock) }
        awaitingHello = awaitingHello.mapValues { _ in Stopwatch(clock) }
        startLoops()
        // The heartbeat first: it tells clients that heard "going away" that the host is back.
        broadcast(.heartbeat)
        broadcastSnapshots()
    }

    /// Stops everything and clears the persisted game, its reference and drafts. The listener and connections
    /// stay up for `shutdownGrace` so clients receive the final snapshot (whoever owns the session must keep it
    /// alive that long).
    public func shutdown() {
        guard !isShutDown else { return }
        isShutDown = true
        stopLoops()
        stopPermissionBrowser()
        localClient.discardPendingDraft()
        let gameID = state.gameID
        enqueueStore { store in
            await store.saveHostGame(nil)
            await store.saveActiveGame(nil)
            await store.clearDrafts(gameID: gameID)
        }
        shutdownGraceTimer = Task { [weak self, clock] in
            do { try await clock.sleep(for: Self.shutdownGrace) } catch { return }
            guard !Task.isCancelled else { return }
            self?.closeTransport()
        }
    }

    /// Returns once the shutdown grace is over and the transport is closed (at once if not shut down). Whoever
    /// keeps the session alive through the grace awaits this rather than a timer of its own, which could run
    /// first and release the session before it closes the transport.
    public func waitForShutdown() async {
        await shutdownGraceTimer?.value
    }

    private func closeTransport() {
        listener?.stop()
        listener = nil
        for connection in openConnections.values { connection.close() }
    }

    // MARK: State changes

    /// Applies `intent` as `sender`; on change persists, broadcasts (skipping `except`) and updates the ad.
    func apply(_ intent: Intent, from sender: PlayerID, except: PlayerID? = nil) -> GameError? {
        guard !isShutDown else { return .gameClosed }
        var next = state
        do throws(GameError) {
            try GameEngine.apply(intent, from: sender, to: &next, using: &rng)
        } catch {
            return error
        }
        if next.version != state.version { commit(next, except: except, restartingTicks: true) }
        return nil
    }

    /// Runs a non-intent change (tick, presence); commits it when `change` returns true.
    func mutate(_ change: (inout GameState) -> Bool) {
        mutate(restartingTicks: true, change)
    }

    private func mutate(restartingTicks: Bool, _ change: (inout GameState) -> Bool) {
        guard !isShutDown else { return }
        var next = state
        if change(&next) { commit(next, restartingTicks: restartingTicks) }
    }

    func markAway(_ player: PlayerID) {
        mutate { GameEngine.setPresence(.away, for: player, in: &$0) }
    }

    /// With `restartingTicks`, a phase change (or a new letter: a re-roll during the reveal keeps the phase)
    /// restarts the tick loop so the next tick is a full `timing.tick` away: the reveal lasts exactly 2 ticks.
    private func commit(_ next: GameState, except: PlayerID? = nil, restartingTicks: Bool = false) {
        let old = state
        state = next
        let newLetter = old.currentRound?.letter != next.currentRound?.letter
        if restartingTicks, old.phase != next.phase || newLetter, tickLoop != nil { startTickLoop() }
        persist()
        broadcastSnapshots(except: except)
        updateAdvertisement()
        localClient.hostStateDidChange(from: old)
        if state.phase == .gameOver { shutdown() }
    }

    // MARK: Broadcast and advertisement

    func broadcastSnapshots(except: PlayerID? = nil) {
        for (player, connection) in playerConnection where player != except {
            send(.snapshot(state.redacted(for: player)), to: connection)
        }
    }

    func broadcast(_ body: WireMessage.Body) {
        for connection in playerConnection.values { send(body, to: connection) }
    }

    func send(_ body: WireMessage.Body, to connection: any Connection) {
        guard let data = try? WireMessage(body: body).encoded() else { return }
        connection.send(data)
    }

    private var hostName: String { state.player(state.hostID)?.name ?? "" }

    func advertisement() -> Advertisement {
        Advertisement(gameID: state.gameID, hostName: hostName, playerCount: state.activePlayers.count,
                      protocolVersion: currentProtocolVersion, joinable: state.phase == .lobby)
    }

    private func updateAdvertisement() {
        let ad = advertisement()
        guard let listener, ad != advertised else { return }
        advertised = ad
        listener.update(ad)
    }

    // MARK: Loops

    private func startLoops() {
        guard heartbeatLoop == nil else { return }
        heartbeatLoop = repeating(every: timing.heartbeat) { $0.heartbeat() }
        startTickLoop()
    }

    private func startTickLoop() {
        tickLoop?.cancel()
        tickLoop = repeating(every: timing.tick) { session in
            session.mutate(restartingTicks: false) { GameEngine.tick(&$0) }
        }
    }

    private func stopLoops() {
        heartbeatLoop?.cancel()
        tickLoop?.cancel()
        heartbeatLoop = nil
        tickLoop = nil
    }

    private func repeating(every interval: Duration,
                           _ body: @escaping @MainActor (HostSession) -> Void) -> Task<Void, Never> {
        Task { [weak self, clock] in
            while true {
                do { try await clock.sleep(for: interval) } catch { return }
                guard !Task.isCancelled, let self else { return }
                body(self)
            }
        }
    }

    /// Sends `.heartbeat` to everyone and marks players away once silent for `awayAfter`. Also restarts a
    /// failed listener (after a backoff) and a permission browser that ended.
    private func heartbeat() {
        restartListenerIfDue()
        if permissionBrowser == nil { startPermissionBrowser() }
        broadcast(.heartbeat)
        for (player, connection) in Array(playerConnection) {
            let silent = lastSeen[player]?.elapsed ?? .zero
            if silent >= timing.dropAfterSilence {
                // Dead, or a phone asleep in a pocket: either way it dials again when it's back, and until
                // then nothing piles up behind a connection nobody reads.
                SessionLog.host.notice("dropping a connection silent for \(silent)")
                drop(connection)
            } else if silent >= timing.awayAfter {
                markAway(player)
            }
        }
        for (id, opened) in awaitingHello where opened.elapsed >= timing.dropAfterSilence {
            SessionLog.host.notice("dropping a connection that never said hello")
            awaitingHello[id] = nil
            openConnections[id]?.close()
        }
    }

    // MARK: Persistence

    /// Store operations run one at a time, in order, so a final clear can't be overtaken by an earlier save.
    func enqueueStore(_ operation: @escaping @MainActor (any GameStore) async -> Void) {
        storeQueue.enqueue(operation)
    }

    /// Saves the latest state; changes arriving while a save is queued are coalesced into it.
    private func persist() {
        guard !isShutDown, !stateWriteQueued else { return }
        stateWriteQueued = true
        enqueueStore { [weak self] store in
            guard let self, !self.isShutDown else { return }
            self.stateWriteQueued = false
            await store.saveHostGame(self.state)
        }
    }
}

/// Recent intent IDs with the ack each got, so a retried intent gets the same reply and isn't applied twice.
struct IntentLog {
    static let capacity = 512
    private var acks: [UUID: GameError?] = [:]
    private var order: [UUID] = []

    /// The recorded ack (`.some(nil)` for success), or nil if `id` is unknown.
    mutating func ack(for id: UUID) -> GameError?? {
        guard let ack = acks[id] else { return nil }
        if let index = order.firstIndex(of: id) { order.append(order.remove(at: index)) }
        return .some(ack)
    }

    mutating func record(_ id: UUID, _ error: GameError?) {
        acks[id] = .some(error)
        order.append(id)
        if order.count > Self.capacity { acks[order.removeFirst()] = nil }
    }
}

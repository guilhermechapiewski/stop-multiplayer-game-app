import Foundation
import Observation
import StopCore
import StopNetworking

/// A joined player's `GameClient`: mirrors the host's snapshots, queues intents until the host acks them
/// (resending after every reconnect), watches the host's liveness and keeps the local answers safe.
/// Reconnection lives in `+Reconnect`.
@MainActor @Observable
public final class ClientSession: GameClient {
    public enum Target: Sendable {
        /// Chosen in the Join list: the first hello asks to (re)join explicitly, so the host takes back a player
        /// it removed.
        case discovered(DiscoveredGame)
        /// Browses until a game with this ID appears.
        case rejoin(gameID: UUID)
    }

    public var localPlayerID: PlayerID { profile.playerID }
    public var isHost: Bool { false }
    public private(set) var state: GameState?
    public internal(set) var hostStatus: HostStatus = .connecting
    public let presenceChanges: AsyncStream<PresenceChange>
    public private(set) var lastError: GameError?
    public private(set) var errorCount = 0
    /// The browser reported that local network access is denied (the UI can point to Settings).
    public internal(set) var isLocalNetworkDenied = false
    /// Set at STOP / give up (optimistic) or on receiving the lock.
    public var frozenAnswers: [String]? { drafts.frozenAnswers }

    let profile: Profile
    let factory: any TransportFactory
    let clock: any Clock<Duration>
    let timing: SessionTiming
    @ObservationIgnored let storeQueue: StoreQueue
    @ObservationIgnored let drafts: RoundDraftCoordinator
    @ObservationIgnored private let presenceContinuation: AsyncStream<PresenceChange>.Continuation

    @ObservationIgnored let gameID: UUID
    /// The endpoint of the last connection attempt.
    @ObservationIgnored var lastEndpoint: EndpointRef?
    /// Where the browser currently sees our game, while browsing.
    @ObservationIgnored var browsedEndpoint: EndpointRef?
    @ObservationIgnored var connection: (any Connection)?
    @ObservationIgnored var isWelcomed = false
    /// Hellos say `explicitRejoin` until the first welcome: only the player's own choice in the Join list, never
    /// an automatic reconnect or a rejoin after relaunch.
    @ObservationIgnored private var asksExplicitRejoin: Bool
    /// Connection attempts since the last welcome; picks the backoff delay.
    @ObservationIgnored var reconnectAttempts = 0
    @ObservationIgnored var reconnectTask: Task<Void, Never>?
    @ObservationIgnored var browser: (any Browser)?
    @ObservationIgnored var isStarted = false
    @ObservationIgnored var isStopped = false

    private struct PendingIntent {
        let id: UUID
        let intent: Intent
    }
    @ObservationIgnored private var pending: [PendingIntent] = []
    @ObservationIgnored private var leaveID: UUID?
    @ObservationIgnored private var leaveTimeout: Task<Void, Never>?
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    @ObservationIgnored private var lastHeard: Stopwatch
    /// Started when the current connection was dialed.
    @ObservationIgnored var dialed: Stopwatch
    /// Started when the host was last lost (or at start, before any welcome).
    @ObservationIgnored private var awaySince: Stopwatch?
    /// Just back in the foreground on a connection that may have died meanwhile: see `SessionTiming.resumeProbe`.
    @ObservationIgnored private var isProbing = false
    /// The host said it's going away on this connection: it stays away until it heartbeats again, whatever
    /// else it still sends on its way out.
    @ObservationIgnored private var hostAnnouncedAway = false

    public init(profile: Profile, target: Target, factory: any TransportFactory, store: any GameStore,
                clock: any Clock<Duration>, timing: SessionTiming = .standard) {
        self.profile = profile
        self.factory = factory
        self.clock = clock
        self.timing = timing
        storeQueue = StoreQueue(store)
        drafts = RoundDraftCoordinator(localPlayerID: profile.playerID, queue: storeQueue, clock: clock,
                                       debounce: timing.draftDebounce)
        (presenceChanges, presenceContinuation) = AsyncStream.makeStream(of: PresenceChange.self)
        lastHeard = Stopwatch(clock)
        dialed = Stopwatch(clock)
        switch target {
        case .discovered(let game):
            gameID = game.advertisement.gameID
            lastEndpoint = game.endpoint
            asksExplicitRejoin = true
        case .rejoin(let id):
            gameID = id
            asksExplicitRejoin = false
        }
        drafts.onSubmit = { [weak self] round, answers in
            self?.enqueue(.submitAnswers(round: round, answers: answers))
        }
    }

    var isEnded: Bool {
        if case .ended = hostStatus { true } else { false }
    }

    /// For tests: intents not yet acked.
    var pendingIntentCount: Int { pending.count }

    // MARK: Lifecycle

    /// Connects to the target (browsing for it first when rejoining) and starts heartbeats.
    public func start() {
        guard !isEnded else { return }
        isStopped = false
        isStarted = true
        if !isWelcomed, awaySince == nil { awaySince = Stopwatch(clock) }
        startWatchdog()
        guard connection == nil else { return }
        if let lastEndpoint {
            connect(to: lastEndpoint)
        } else {
            startBrowsing()
        }
    }

    /// Scene background: tell the host, stop heartbeats, write the pending draft.
    public func suspend() {
        guard !isEnded else { return }
        if isWelcomed { transmit(.goingAway) }
        stopWatchdog()
        drafts.flush()
    }

    /// Scene foreground: heartbeats again, and reconnect at once if not connected.
    public func resume() {
        guard !isEnded, isStarted else { return }
        lastHeard = Stopwatch(clock)
        startWatchdog()
        if isWelcomed {
            // The connection may have died while the app was suspended: say hi now (the host shows us back
            // at once) and expect to hear from it shortly.
            isProbing = true
            transmit(.heartbeat)
            return
        }
        reconnectAttempts = 0
        reconnectNow()
    }

    /// Tears everything down (the game stays persisted for a later rejoin).
    public func stop() {
        isStopped = true
        isStarted = false
        stopWatchdog()
        cancelReconnect()
        stopBrowsing()
        drafts.flush()
        closeConnection()
        awaySince = nil
        if !isEnded { hostStatus = .connecting }
    }

    /// Gives up on the game without telling the host (e.g. the player cancels a rejoin): stops, then forgets
    /// the game and its drafts, queued after any draft write still pending so none is left behind.
    public func abandon() {
        stop()
        end(.leftGame)
    }

    // MARK: GameClient

    public func send(_ intent: Intent) {
        guard !isEnded else { return }
        drafts.willSend(intent)
        enqueue(intent)
    }

    public func saveDraft(_ answers: [String]) { drafts.saveDraft(answers) }

    public func draft() async -> [String]? { await drafts.draft() }

    /// Sends `.leave`, waits up to 1 s for its ack, then says `.bye` and ends.
    ///
    /// A leave made while disconnected is not kept for later: delivering it would need a persisted outbox and a
    /// connection running outside any game, just to turn an "away" chip into "left" (the host can remove the
    /// player instead).
    public func leave() {
        guard !isEnded, leaveID == nil else { return }
        leaveID = enqueue(.leave)
        leaveTimeout = Task { [weak self, clock] in
            do { try await clock.sleep(for: .seconds(1)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.finishLeaving()
        }
    }

    private func finishLeaving() {
        guard !isEnded else { return }
        if isWelcomed { transmit(.bye) }
        end(.leftGame)
    }

    // MARK: Intents

    @discardableResult
    private func enqueue(_ intent: Intent) -> UUID {
        let item = PendingIntent(id: UUID(), intent: intent)
        pending.append(item)
        if isWelcomed { transmit(.intent(id: item.id, intent)) }
        return item.id
    }

    private func record(_ error: GameError?) {
        lastError = error
        if error != nil { errorCount += 1 }
    }

    private func acked(_ id: UUID, error: GameError?) {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return }
        let item = pending.remove(at: index)
        switch item.intent {
        case .stop, .giveUp:
            // A resend the host already applied (a restart lost its intent log): `.alreadyStopped`, or
            // `.wrongPhase` once the round locked with my answers recorded.
            let recorded = state?.currentRound?.answers[localPlayerID] != nil
            let error = error == .alreadyStopped || (error == .wrongPhase && recorded) ? nil : error
            record(error)
            if error == nil { drafts.stopAccepted() } else { drafts.stopRejected() }
        default:
            record(error)
        }
        if id == leaveID { finishLeaving() }
    }

    // MARK: Messages

    func transmit(_ body: WireMessage.Body) {
        guard let connection, let data = try? WireMessage(body: body).encoded() else { return }
        connection.send(data)
    }

    func connectionReady() {
        SessionLog.client.info("connected, saying hello")
        transmit(.hello(playerID: profile.playerID, name: profile.name, gameID: gameID, lastVersion: state?.version,
                        explicitRejoin: asksExplicitRejoin, secret: profile.secret))
    }

    func receive(_ data: Data) {
        guard let message = try? WireMessage.decode(data) else {
            SessionLog.client.error("dropped an undecodable message (\(data.count) bytes)")
            return
        }
        if message.body == .goingAway {
            hostAnnouncedAway = true
            hostWentAway()
            return
        }
        heard(message.body)
        switch message.body {
        case .welcome(let welcome):
            SessionLog.client.info("welcomed at version \(welcome.version)")
            isWelcomed = true
            asksExplicitRejoin = false
            reconnectAttempts = 0
            cancelReconnect()
            stopBrowsing()
            if !isEnded { hostStatus = .connected }
            // The welcome is authoritative even if older than what we saw (the host may have restored an
            // earlier save).
            apply(welcome)
            guard !isEnded else { return }
            // After applying it: a STOP queued for a round that's over was dropped there.
            for item in pending { transmit(.intent(id: item.id, item.intent)) }
            let ref = ActiveGameRef(gameID: welcome.gameID, role: .client,
                                    hostName: welcome.player(welcome.hostID)?.name ?? "")
            storeQueue.enqueue { await $0.saveActiveGame(ref) }
        case .rejected(let reason):
            SessionLog.client.notice("rejected: \(reason.rawValue, privacy: .public)")
            switch reason {
            case .versionMismatch: end(.versionMismatch)
            case .gameClosed, .wrongGame: end(.gameClosed)
            }
        case .snapshot(let snapshot):
            guard isWelcomed else { return }
            if let state, snapshot.gameID == state.gameID, snapshot.version <= state.version { return }
            apply(snapshot)
        case .ack(let id, let error):
            acked(id, error: error)
        case .heartbeat, .hello, .intent, .goingAway, .bye:
            break
        }
    }

    private func apply(_ next: GameState) {
        let old = state
        state = next
        // A STOP or give up still waiting to be sent belongs to the round it was made in.
        let before = pending.count
        pending.removeAll { item in
            switch item.intent {
            case .stop(let round?, _), .giveUp(let round?, _): round != next.currentRound?.number
            default: false
            }
        }
        let droppedStop = pending.count != before
        for change in PresenceDiff.changes(from: old, to: next) where change.playerID != localPlayerID {
            presenceContinuation.yield(change)
        }
        if next.player(localPlayerID)?.presence == .removed {
            end(.removed)
        } else if next.phase == .gameOver {
            end(.gameOver)
        } else {
            drafts.stateDidChange(next)
            if droppedStop { drafts.stopRejected() }
        }
    }

    // MARK: Host liveness

    /// The connection is gone: what was only true of it no longer is.
    func connectionDidReset() {
        isWelcomed = false
        isProbing = false
        hostAnnouncedAway = false
    }

    private func heard(_ body: WireMessage.Body) {
        lastHeard = Stopwatch(clock)
        isProbing = false
        switch body {
        case .heartbeat, .welcome: hostAnnouncedAway = false
        default: break
        }
        // A host on its way to the background may still answer an intent: it's away all the same.
        guard !hostAnnouncedAway else { return }
        awaySince = nil
        if isWelcomed, !isEnded, hostStatus != .connected { hostStatus = .connected }
    }

    /// The host went quiet, said it's going away, or the connection dropped.
    func hostWentAway() {
        guard !isEnded else { return }
        switch hostStatus {
        case .connected:
            hostStatus = .away
            awaySince = Stopwatch(clock)
        case .connecting, .away, .mayBeGone, .ended:
            break
        }
    }

    private func startWatchdog() {
        guard watchdog == nil else { return }
        watchdog = Task { [weak self, clock, timing] in
            while true {
                do { try await clock.sleep(for: timing.heartbeat) } catch { return }
                guard !Task.isCancelled, let self else { return }
                self.watch()
            }
        }
    }

    private func stopWatchdog() {
        watchdog?.cancel()
        watchdog = nil
    }

    /// Every heartbeat interval: send a heartbeat, update the host's status from how long it's been quiet, and
    /// recycle a connection that has gone silent (half-open) or never got a welcome.
    private func watch() {
        guard !isEnded else { return stopWatchdog() }
        // A browser that failed before anything was found (e.g. a rejoin) is retried here.
        if connection == nil, browser == nil { startBrowsing() }
        if isWelcomed {
            transmit(.heartbeat)
            let quiet = lastHeard.elapsed
            if isProbing, quiet >= timing.resumeProbe {
                SessionLog.client.notice("no word from the host after resuming: reconnecting")
                hostWentAway()
                recycleConnection()
            } else {
                if quiet >= timing.awayAfter { hostWentAway() }
                if quiet >= timing.reconnectAfterSilence {
                    SessionLog.client.notice("host silent: reconnecting")
                    recycleConnection()
                }
            }
        } else if connection != nil, dialed.elapsed >= timing.dialTimeout {
            SessionLog.client.notice("not welcomed in time: dialing again")
            recycleConnection()
        }
        if hostStatus == .away || hostStatus == .connecting, let awaySince, awaySince.elapsed >= timing.hostGoneAfter {
            hostStatus = .mayBeGone
        }
    }

    // MARK: Ending

    func end(_ reason: EndReason) {
        guard !isEnded else { return }
        SessionLog.client.notice("ended: \(String(describing: reason), privacy: .public)")
        hostStatus = .ended(reason)
        stopWatchdog()
        cancelReconnect()
        stopBrowsing()
        leaveTimeout?.cancel()
        closeConnection()
        pending = []
        drafts.close(clearing: gameID)
        // Only if it still points at this game: another game may have been joined since.
        storeQueue.enqueue { [gameID] store in
            if await store.loadActiveGame()?.gameID == gameID { await store.saveActiveGame(nil) }
        }
    }
}

import AppKit

struct GameExitTracker {
    enum Action: Equatable {
        case wait
        case quit(WatchedProcess)
        case forceQuit(WatchedProcess)
        case finish
    }

    private var games: Set<WatchedProcess> = []
    private var launchers: Set<WatchedProcess> = []
    private var waitForLaunchUntil: TimeInterval
    private var lastSnapshotAt: TimeInterval
    private var gameMissingSince: TimeInterval?
    private var quitRequest: (launcher: WatchedProcess, time: TimeInterval)?
    private var forceRequestedAt: TimeInterval?

    init(now: TimeInterval) {
        waitForLaunchUntil = now + 45
        lastSnapshotAt = now
    }

    mutating func advance(_ snapshot: GameExitSnapshot?, now: TimeInterval,
                          hasExited: (WatchedProcess) -> Bool, permitsCleanup: () -> Bool) -> Action {
        guard let snapshot else {
            gameMissingSince = nil
            if now - lastSnapshotAt >= 45 { return .finish }
            return games.isEmpty && now >= waitForLaunchUntil ? .finish : .wait
        }
        lastSnapshotAt = now
        if !snapshot.games.isEmpty {
            games.formUnion(snapshot.games)
            launchers.formUnion(snapshot.launchers)
            clearExitTimers()
            return .wait
        }

        if games.isEmpty {
            // Keep watching while Nexon is installing, downloading or waiting for sign-in.
            if !snapshot.launchers.isEmpty { waitForLaunchUntil = now + 45 }
            return now >= waitForLaunchUntil ? .finish : .wait
        }
        guard games.allSatisfy(hasExited) else {
            clearExitTimers()
            return .wait
        }

        if gameMissingSince == nil { gameMissingSince = now }
        guard let missingSince = gameMissingSince, now - missingSince >= 6 else { return .wait }
        let remaining = snapshot.launchers
        guard remaining.count == 1, let launcher = remaining.first, launchers.contains(launcher),
              permitsCleanup() else { return .finish }

        if let forcedAt = forceRequestedAt { return now - forcedAt >= 4 ? .finish : .wait }
        if let request = quitRequest {
            guard request.launcher == launcher else { return .finish }
            guard now - request.time >= 5 else { return .wait }
            forceRequestedAt = now
            return .forceQuit(launcher)
        }
        quitRequest = (launcher, now)
        return .quit(launcher)
    }

    private mutating func clearExitTimers() {
        gameMissingSince = nil
        quitRequest = nil
        forceRequestedAt = nil
    }
}

// Reuse the launcher's bottle-specific process snapshot. A temporary gap in
// observation must not launch a second helper for an already watched game.
struct GameFocusRecovery {
    private var lastGame: WatchedProcess?

    mutating func shouldStart(for snapshot: GameExitSnapshot?) -> Bool {
        guard let games = snapshot?.games, games.count == 1,
              let game = games.first, game != lastGame else { return false }
        lastGame = game
        return true
    }
}

struct GameExitSnapshotCache {
    private var playing: GameExitSnapshot?
    private var nextFullScan: TimeInterval = 0

    mutating func read(now: TimeInterval, isCurrent: (WatchedProcess) -> Bool,
                       refresh: () -> GameExitSnapshot?) -> GameExitSnapshot? {
        if let playing, now < nextFullScan,
           playing.games.allSatisfy(isCurrent), playing.launchers.allSatisfy(isCurrent) {
            return playing
        }

        let fresh = refresh()
        if let fresh, !fresh.games.isEmpty {
            playing = fresh
            nextFullScan = now + 30
        } else {
            // Login, uncertain snapshots, and exit cleanup always need a live scan.
            playing = nil
        }
        return fresh
    }
}

// A process can exist while it is still loading. Hand the Dock over only
// after the verified game owns a normal window. Once acknowledged, the usual
// cheap process watch is sufficient for the rest of that game.
private struct GameDockPresentation {
    let session: String
    private struct Pair: Equatable {
        let game: WatchedProcess
        let client: WatchedProcess
    }
    private var confirmed: Pair?
    private var visibleGame: WatchedProcess?
    private var retryAt: TimeInterval = 0

    init(session: String) { self.session = session }

    mutating func update(_ snapshot: GameExitSnapshot?, now: TimeInterval) {
        guard let snapshot, snapshot.games.count == 1, snapshot.launchers.count == 1,
              let game = snapshot.games.first, let client = snapshot.launchers.first else { return }
        let pair = Pair(game: game, client: client)
        guard confirmed != pair, now >= retryAt else { return }
        retryAt = now + 2
        guard let nexon = NSRunningApplication(processIdentifier: client.pid) else { return }
        if nexon.activationPolicy == .accessory {
            confirmed = pair
            return
        }
        if visibleGame != game {
            guard NSRunningApplication(processIdentifier: game.pid)?.activationPolicy == .regular,
                  let windows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
                    as? [[String: Any]], windows.contains(where: { window in
                        guard window[kCGWindowOwnerPID as String] as? pid_t == game.pid,
                              window[kCGWindowLayer as String] as? Int == 0,
                              let rect = window[kCGWindowBounds as String] as? [String: CGFloat] else { return false }
                        return (rect["Width"] ?? 0) >= 320 && (rect["Height"] ?? 0) >= 180
                    }) else { return }
            visibleGame = game
        }
        DistributedNotificationCenter.default().postNotificationName(.init("io.github.kimi7011.mabinogi.game-window"),
            object: session, userInfo: ["game": Int(game.pid), "client": Int(client.pid)], deliverImmediately: true)
        retryAt = now + 5
    }
}

final class GameExitMonitor {
    let processes: GameExitProcesses
    private var tracker: GameExitTracker
    private var timer: Timer?
    private var focusRecovery = GameFocusRecovery()
    private var snapshotCache = GameExitSnapshotCache()
    private var dock: GameDockPresentation?

    init(bottle: NexonBottle, wine: URL, alternateWine: URL? = nil, dockSession: String? = nil) {
        dock = dockSession.map(GameDockPresentation.init(session:))
        processes = GameExitProcesses(bottle: bottle, wine: wine, alternateWine: alternateWine)
        tracker = GameExitTracker(now: ProcessInfo.processInfo.systemUptime)
    }

    func start(onGame: @escaping () -> Void, onFinish: @escaping () -> Void) {
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            let snapshot = self.snapshotCache.read(now: ProcessInfo.processInfo.systemUptime,
                                                   isCurrent: self.processes.isCurrent,
                                                   refresh: self.processes.snapshot)
            self.dock?.update(snapshot, now: ProcessInfo.processInfo.systemUptime)
            if self.focusRecovery.shouldStart(for: snapshot) { onGame() }
            let action = self.tracker.advance(snapshot, now: ProcessInfo.processInfo.systemUptime,
                                              hasExited: self.processes.hasExited,
                                              permitsCleanup: self.processes.permitsCleanup)
            switch action {
            case .wait: break
            case .quit(let launcher): self.processes.requestQuit(launcher, force: false)
            case .forceQuit(let launcher): self.processes.requestQuit(launcher, force: true)
            case .finish:
                self.stop()
                onFinish()
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }
}

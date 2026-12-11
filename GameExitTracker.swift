import Foundation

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

final class GameExitMonitor {
    private let processes: GameExitProcesses
    private var tracker: GameExitTracker
    private var timer: Timer?
    private var focusRecovery = GameFocusRecovery()
    private var snapshotCache = GameExitSnapshotCache()

    init(bottle: NexonBottle, wine: URL, alternateWine: URL? = nil) {
        processes = GameExitProcesses(bottle: bottle, wine: wine, alternateWine: alternateWine)
        tracker = GameExitTracker(now: ProcessInfo.processInfo.systemUptime)
    }

    func start(onGame: @escaping () -> Void, onFinish: @escaping () -> Void) {
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            let snapshot = self.snapshotCache.read(now: ProcessInfo.processInfo.systemUptime,
                                                   isCurrent: self.processes.isCurrent,
                                                   refresh: self.processes.snapshot)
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

import Foundation

struct GameExitTracker {
    private var games: Set<WatchedProcess> = []
    private var waitForLaunchUntil: TimeInterval
    private var lastSnapshotAt: TimeInterval
    private var gameMissingSince: TimeInterval?

    init(now: TimeInterval) {
        waitForLaunchUntil = now + 45
        lastSnapshotAt = now
    }

    mutating func finished(_ snapshot: GameExitSnapshot?, now: TimeInterval,
                           hasExited: (WatchedProcess) -> Bool) -> Bool {
        guard let snapshot else {
            gameMissingSince = nil
            return now - lastSnapshotAt >= 45 || (games.isEmpty && now >= waitForLaunchUntil)
        }
        lastSnapshotAt = now
        if !snapshot.games.isEmpty {
            games.formUnion(snapshot.games)
            gameMissingSince = nil
            return false
        }

        if games.isEmpty {
            // Nexon can be waiting for sign-in, a download, or the first game process.
            if !snapshot.launchers.isEmpty { waitForLaunchUntil = now + 45 }
            return now >= waitForLaunchUntil
        }
        guard games.allSatisfy(hasExited) else {
            gameMissingSince = nil
            return false
        }
        // Allow a replacement game process to appear before retiring our monitor.
        // Nexon owns its windows and can keep the same session for the next launch.
        if let since = gameMissingSince { return now - since >= 6 }
        gameMissingSince = now
        return false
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
            // Login, uncertain snapshots, and game exits always need a live scan.
            playing = nil
        }
        return fresh
    }
}

final class GameExitMonitor {
    let processes: GameExitProcesses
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
            if self.tracker.finished(snapshot, now: ProcessInfo.processInfo.systemUptime, hasExited: self.processes.hasExited) {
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

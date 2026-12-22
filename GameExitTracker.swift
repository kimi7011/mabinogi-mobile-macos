import Foundation

struct GameExitTracker {
    private var games: Set<WatchedProcess> = []
    private var waitForLaunchUntil: TimeInterval
    private var lastSnapshotAt: TimeInterval
    private var gameMissingSince: TimeInterval?

    var awaitingFirstGame: Bool { games.isEmpty }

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
            // A replacement can arrive before the previous game disappears.
            // Keep missing identities only until their exit is confirmed.
            if games != snapshot.games {
                games = games.filter { snapshot.games.contains($0) || !hasExited($0) }
                games.formUnion(snapshot.games)
            }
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
    private var cached: GameExitSnapshot?
    private var nextFullScan: TimeInterval = 0

    mutating func read(now: TimeInterval, isCurrent: (WatchedProcess) -> Bool,
                       canReuseLogin: () -> Bool,
                       refresh: () -> GameExitSnapshot?) -> GameExitSnapshot? {
        if let cached, now < nextFullScan {
            if !cached.games.isEmpty {
                if cached.games.allSatisfy(isCurrent) { return cached }
            } else if cached.launchers.allSatisfy(isCurrent), canReuseLogin() {
                return cached
            }
        }

        let fresh = refresh()
        if let fresh, !fresh.games.isEmpty || !fresh.launchers.isEmpty {
            cached = fresh
            // During login or downloads, look for a newly visible game every
            // tick and revalidate every five seconds even if it is hidden.
            nextFullScan = now + (fresh.games.isEmpty ? 5 : 30)
        } else {
            cached = nil
        }
        return fresh
    }
}

final class GameExitMonitor {
    let processes: GameExitProcesses
    private var tracker: GameExitTracker
    private(set) var timer: Timer?
    private var focusRecovery = GameFocusRecovery()
    private var snapshotCache = GameExitSnapshotCache()
    private var backgroundLoad: GameBackgroundLoad?
    private var displayGuard: GameDisplayGuard?

    init(bottle: NexonBottle, wine: URL, alternateWine: URL? = nil) {
        processes = GameExitProcesses(bottle: bottle, wine: wine, alternateWine: alternateWine)
        tracker = GameExitTracker(now: ProcessInfo.processInfo.systemUptime)
    }

    deinit { stop() }

    func start(backgroundMode: GameBackgroundLoad.Mode? = nil, onGame: @escaping () -> Void, onFinish: @escaping () -> Void) {
        // The run loop retains a repeating timer until it is invalidated.
        stop()
        if let backgroundMode { backgroundLoad = GameBackgroundLoad(mode: backgroundMode) }
        if !UserDefaults.standard.bool(forKey: "DisableWindowServerWarning") { displayGuard = GameDisplayGuard() }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            let snapshot = self.snapshotCache.read(now: ProcessInfo.processInfo.systemUptime,
                                                   isCurrent: self.processes.isCurrent,
                                                   canReuseLogin: {
                                                       self.tracker.awaitingFirstGame && !self.processes.hasGameCandidate()
                                                   },
                                                   refresh: self.processes.snapshot)
            if self.focusRecovery.shouldStart(for: snapshot) { onGame() }
            self.backgroundLoad?.update(snapshot)
            self.displayGuard?.update(snapshot)
            if self.tracker.finished(snapshot, now: ProcessInfo.processInfo.systemUptime, hasExited: self.processes.hasExited) {
                self.stop()
                onFinish()
            }
        }
        self.timer = timer
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        backgroundLoad = nil
        displayGuard = nil
    }
}

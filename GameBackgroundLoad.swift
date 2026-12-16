import AppKit
import Darwin

// An interactive client takes a shared lock on .interactive, then waits
// for .reduced to be released before sending input. Only live locks count.
struct GameSchedulingLocks {
    let directory: URL

    func path(_ game: WatchedProcess, _ kind: String) -> String {
        let name = "mabi-\(game.pid)-\(game.startSeconds)-\(game.startMicroseconds).\(kind)"
        return directory.appendingPathComponent(name).path
    }

    func interactive(_ game: WatchedProcess) -> Bool {
        let fd = open(path(game, "interactive"), O_RDONLY | O_EXLOCK | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return errno != ENOENT }
        close(fd)
        return false
    }

    func reserve(_ game: WatchedProcess) -> FileHandle? {
        let fd = open(path(game, "reduced"), O_RDONLY | O_CREAT | O_EXLOCK | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return nil }
        // A request could have arrived between the last tick and this open.
        if interactive(game) { close(fd); return nil }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }
}

// One game in the selected bottle. Use the monitor's existing tick, never a
// process-name search. Both CPU time and mach_absolute_time are Mach ticks.
final class GameBackgroundLoad {
    struct Sample {
        let time: UInt64
        let cpu: UInt64
        let priority: Int32
    }

    private let read: (WatchedProcess) -> Sample?
    private let apply: (WatchedProcess, Bool) -> Bool
    private let interval: UInt64
    private var baseline: (game: WatchedProcess, sample: Sample)?
    private var lowered: WatchedProcess?
    private var restorePending = false
    private var activation: NSObjectProtocol?
    private let locks: GameSchedulingLocks
    private var reservation: FileHandle?

    init(interval: UInt64, locks: GameSchedulingLocks, read: @escaping (WatchedProcess) -> Sample?,
         apply: @escaping (WatchedProcess, Bool) -> Bool) {
        self.interval = interval
        self.locks = locks
        self.read = read
        self.apply = apply
    }

    convenience init() {
        var scale = mach_timebase_info_data_t()
        mach_timebase_info(&scale)
        self.init(interval: 15_000_000_000 * UInt64(scale.denom) / UInt64(scale.numer),
                  locks: GameSchedulingLocks(directory: FileManager.default.temporaryDirectory),
                  read: Self.sample, apply: Self.setBackground)
        activation = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self?.activated(app?.processIdentifier)
        }
    }

    deinit {
        if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation) }
        reset()
    }

    private static func sample(_ game: WatchedProcess) -> Sample? {
        var info = proc_taskallinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard game.pid > 0, proc_pidinfo(game.pid, PROC_PIDTASKALLINFO, 0, &info, size) == size,
              info.pbsd.pbi_pid == UInt32(game.pid), info.pbsd.pbi_uid == getuid(),
              info.pbsd.pbi_start_tvsec == game.startSeconds,
              info.pbsd.pbi_start_tvusec == game.startMicroseconds else { return nil }
        let task = info.ptinfo
        return Sample(time: mach_absolute_time(), cpu: task.pti_total_user + task.pti_total_system,
                      priority: task.pti_priority)
    }

    private static func setBackground(_ game: WatchedProcess, _ enabled: Bool) -> Bool {
        if enabled && !isBackground(game) { return false }
        // Revalidate after observation. Never undo a policy on a recycled PID.
        errno = 0
        guard let current = sample(game) else {
            // No restoration is needed after exit or an identity mismatch.
            return !enabled && (errno == ESRCH || errno == 0)
        }
        if enabled {
            guard current.priority > 4 else { return false }
        } else if current.priority > 4 {
            return true
        }
        return setpriority(PRIO_DARWIN_PROCESS, id_t(game.pid), enabled ? PRIO_DARWIN_BG : 0) == 0
    }

    private static func isBackground(_ game: WatchedProcess) -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier > 0,
              front.processIdentifier != game.pid,
              let app = NSRunningApplication(processIdentifier: game.pid),
              app.executableURL?.lastPathComponent == "MabinogiMobile.exe" else { return false }
        return !app.isActive && !app.isTerminated
    }

    func update(_ snapshot: GameExitSnapshot?) {
        guard let games = snapshot?.games, games.count == 1, let game = games.first,
              Self.isBackground(game) else { reset(); return }
        observe(game)
    }

    func activated(_ pid: pid_t?) {
        if pid == nil || pid == lowered?.pid || pid == baseline?.game.pid { reset() }
    }

    func reset() {
        baseline = nil
        guard let game = lowered else { return }
        restorePending = !apply(game, false)
        if !restorePending {
            lowered = nil
            reservation = nil
        }
    }

    func observe(_ game: WatchedProcess) {
        let interactive = locks.interactive(game)
        if let old = lowered {
            if old == game && !restorePending && !interactive { return }
            if old != game && old.pid == game.pid {
                lowered = nil
                reservation = nil
                restorePending = false
            } else { reset() }
            guard lowered == nil else { return }
        }
        if interactive { baseline = nil; return }
        guard let sample = read(game), sample.priority > 4 else { baseline = nil; return }
        guard let first = baseline, first.game == game, sample.time >= first.sample.time,
              sample.cpu >= first.sample.cpu else { baseline = (game, sample); return }
        let elapsed = sample.time - first.sample.time
        guard elapsed >= interval else { return }
        baseline = (game, sample)
        // At least 1.5 busy cores over 15 seconds. Discard gaps and keep the
        // policy until activation instead of oscillating as CPU usage drops.
        if elapsed < interval * 2, sample.cpu - first.sample.cpu >= elapsed + elapsed / 2,
           let held = locks.reserve(game), apply(game, true) {
            reservation = held
            lowered = game
            baseline = nil
        }
    }
}

import AppKit
import CoreAudio
import Darwin

enum GameWindowState {
    typealias Window = (id: CGWindowID, onScreen: Bool)

    static func mainWindow(_ pid: pid_t) -> Window? {
        guard let windows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        return mainWindow(pid, in: windows)
    }

    static func mainWindow(_ pid: pid_t, in windows: [[String: Any]]) -> Window? {
        guard pid > 0 else { return nil }
        var match: Window?
        for window in windows where window[kCGWindowOwnerPID as String] as? pid_t == pid {
            guard let layer = window[kCGWindowLayer as String] as? Int else { return nil }
            guard layer == 0 else { continue }
            guard let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let width = bounds["Width"] as? NSNumber, let height = bounds["Height"] as? NSNumber else { return nil }
            guard width.doubleValue >= 640, height.doubleValue >= 360 else { continue }
            guard match == nil, let id = window[kCGWindowNumber as String] as? CGWindowID,
                  id != kCGNullWindowID else { return nil }
            // Core Graphics omits this optional key for off-screen windows.
            let flag = window[kCGWindowIsOnscreen as String]
            guard flag == nil || flag is Bool else { return nil }
            match = (id, flag as? Bool ?? false)
        }
        return match
    }

    static func minimized(_ pid: pid_t) -> Bool {
        // Another Space or a missing window is not evidence of minimization.
        // Do not request Accessibility access or read window titles.
        guard AXIsProcessTrusted(), mainWindow(pid)?.onScreen == false else { return false }
        let app = AXUIElementCreateApplication(pid)
        var list: CFTypeRef?, minimized: CFTypeRef?, owner: pid_t = 0
        guard AXUIElementSetMessagingTimeout(app, 0.1) == .success,
              AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &list) == .success,
              let windows = list as? [AXUIElement], windows.count == 1, let window = windows.first,
              AXUIElementGetPid(window, &owner) == .success, owner == pid,
              AXUIElementSetMessagingTimeout(window, 0.1) == .success,
              AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &minimized) == .success
        else { return false }
        return minimized as? Bool == true
    }
}

// An interactive client takes a shared lock on .interactive, then waits
// for .reduced to be released before sending input. Only live locks count.
// WineMetalLayer also checks for an exclusive .reduced lock before pacing
// the game's drawables. Keep the filename in sync with the driver patch.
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
    enum Mode { case frameRate, priority }

    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        let key = "ReduceBackgroundGameLoad"
        return defaults.object(forKey: key) == nil || defaults.bool(forKey: key)
    }

    struct Sample {
        let time: UInt64
        let cpu: UInt64
        let priority: Int32
    }

    private let read: (WatchedProcess) -> Sample?
    private let audioOutput: (pid_t) -> Bool?
    private let mode: Mode
    private let applyPriority: (WatchedProcess, Bool) -> Bool
    private let interval: UInt64
    private var baseline: (game: WatchedProcess, sample: Sample)?
    private var lowered: WatchedProcess?
    private var restorePending = false
    private var activation: NSObjectProtocol?
    private let locks: GameSchedulingLocks
    private var reservation: FileHandle?
    private var nextDockCheck: (game: WatchedProcess, time: TimeInterval)?

    init(mode: Mode = .priority, interval: UInt64, locks: GameSchedulingLocks, audioOutput: @escaping (pid_t) -> Bool?,
         read: @escaping (WatchedProcess) -> Sample?,
         apply: @escaping (WatchedProcess, Bool) -> Bool) {
        self.mode = mode
        self.interval = interval
        self.locks = locks
        self.audioOutput = audioOutput
        self.read = read
        self.applyPriority = apply
    }

    convenience init(mode: Mode) {
        var scale = mach_timebase_info_data_t()
        mach_timebase_info(&scale)
        self.init(mode: mode, interval: 15_000_000_000 * UInt64(scale.denom) / UInt64(scale.numer),
                  locks: GameSchedulingLocks(directory: FileManager.default.temporaryDirectory),
                  audioOutput: Self.audioOutputActive,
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

    // PRIO_DARWIN_BG applies to the whole Wine client, including audio callbacks.
    // Query only this game's output state. A successful lookup with no HAL client
    // means no output, whereas an unsupported property or failed read is unknown.
    static func audioOutputActive(_ pid: pid_t) -> Bool? {
        var query = pid
        var client = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout.size(ofValue: client))
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        guard pid > 0,
              AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                         UInt32(MemoryLayout<pid_t>.size), &query, &size, &client) == noErr,
              size == MemoryLayout<AudioObjectID>.size else { return nil }
        guard client != kAudioObjectUnknown else { return false }
        var running: UInt32 = 0
        size = UInt32(MemoryLayout.size(ofValue: running))
        address.mSelector = kAudioProcessPropertyIsRunningOutput
        guard AudioObjectGetPropertyData(client, &address, 0, nil, &size, &running) == noErr,
              size == MemoryLayout<UInt32>.size, running <= 1 else { return nil }
        return running == 1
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
        if enabled {
            guard let front = inForeground(game), !front || GameWindowState.minimized(game.pid) else { return false }
        }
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

    private static func inForeground(_ game: WatchedProcess) -> Bool? {
        guard let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier > 0,
              let app = NSRunningApplication(processIdentifier: game.pid),
              !app.isTerminated,
              app.executableURL?.lastPathComponent == "MabinogiMobile.exe" else { return nil }
        return front.processIdentifier == game.pid || app.isActive
    }

    func update(_ snapshot: GameExitSnapshot?, now: TimeInterval = ProcessInfo.processInfo.systemUptime,
                foreground: (WatchedProcess) -> Bool? = GameBackgroundLoad.inForeground,
                minimized: (pid_t) -> Bool = GameWindowState.minimized) {
        guard let games = snapshot?.games, games.count == 1, let game = games.first,
              let front = foreground(game) else { reset(); return }
        // A minimized game can remain the active application. Only cache negative
        // results so a restore without an activation event is seen on the next tick.
        if front {
            if let nextDockCheck, nextDockCheck.game == game, now < nextDockCheck.time { reset(); return }
            guard minimized(game.pid) else {
                nextDockCheck = (game, now + 5)
                reset()
                return
            }
        }
        nextDockCheck = nil
        observe(game)
    }

    func activated(_ pid: pid_t?) {
        if pid == nil || pid == lowered?.pid || pid == baseline?.game.pid { reset() }
    }

    func reset() {
        baseline = nil
        guard let game = lowered else { return }
        restorePending = mode == .priority && !applyPriority(game, false)
        if !restorePending {
            lowered = nil
            reservation = nil
        }
    }

    func observe(_ game: WatchedProcess) {
        // A frame cap never changes the priority of the mixer. On runtimes
        // without the driver, release the old priority policy on playback.
        let protect = locks.interactive(game) || (mode == .priority && audioOutput(game.pid) != false)
        if let old = lowered {
            if old == game && !restorePending && !protect { return }
            if old != game && old.pid == game.pid {
                lowered = nil
                reservation = nil
                restorePending = false
            } else { reset() }
            guard lowered == nil else { return }
        }
        if protect { baseline = nil; return }
        guard let sample = read(game), sample.priority > 4 else { baseline = nil; return }
        guard let first = baseline, first.game == game, sample.time >= first.sample.time,
              sample.cpu >= first.sample.cpu else { baseline = (game, sample); return }
        let elapsed = sample.time - first.sample.time
        guard elapsed >= interval else { return }
        baseline = (game, sample)
        // For the private driver the reservation itself is the signal. Even
        // a mostly idle scene can be drawing 60+ frames per second. Retain
        // the CPU threshold only for the process-wide fallback.
        if elapsed < interval * 2,
           mode == .frameRate || sample.cpu - first.sample.cpu >= elapsed + elapsed / 2,
           let held = locks.reserve(game), mode == .frameRate || applyPriority(game, true) {
            reservation = held
            lowered = game
            baseline = nil
        }
    }
}

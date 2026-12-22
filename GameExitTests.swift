import CoreGraphics
import Darwin
import Foundation

// Reproduce issue #8 without an installed CrossOver, a writable source or
// any of the optional, build-specific modules.
private func testPrivateKernelBase(wine: URL, cache: URL, original: Data, patched: Data) throws {
    let fm = FileManager.default
    let relative = "lib/wine/x86_64-windows/kernelbase.dll"
    let source = wine.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(relative)
    let directory = source.deletingLastPathComponent()
    let backup = directory.appendingPathComponent(BottleProcessMemory.backupName)
    let fixture = try Data(contentsOf: source)
    defer {
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
        try? fixture.write(to: source, options: .atomic)
    }
    try original.write(to: source, options: .atomic)
    try fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: source.path)
    try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
    let install = ZhuyinRuntime.installation(for: wine, useInput: false, in: cache)!
    let copy = install.target.appendingPathComponent(relative)
    precondition(install.modules.isEmpty && !install.ready())
    let launched = try ZhuyinRuntime.prepare(install)
    precondition(launched == install.wine && launched != wine && install.ready())
    precondition((try? Data(contentsOf: copy)) == patched)
    let oldServer = install.target.appendingPathComponent("bin/wineserver").resolvingSymlinksInPath()
    func acceptsOldRuntime() -> Bool {
        ZhuyinRuntime.previousWine(forServer: oldServer, matching: wine, in: cache)?.resolvingSymlinksInPath().path ==
            launched.resolvingSymlinksInPath().path
    }
    precondition(acceptsOldRuntime())
    precondition(ZhuyinRuntime.previousWine(forServer: oldServer, matching: wine, in: cache.appendingPathComponent("other")) == nil)
    for name in ["bin/wineserver", "bin/wine", "lib/wine/x86_64-unix/wine"] {
        let file = install.target.appendingPathComponent(name)
        let data = try Data(contentsOf: file)
        try Data("changed".utf8).write(to: file, options: .atomic)
        precondition(!acceptsOldRuntime())
        try data.write(to: file, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }
    precondition(acceptsOldRuntime())
    // Keep the patch signature intact while corrupting a different byte.
    var corrupt = patched
    corrupt[0] ^= 1
    precondition(BottleProcessMemory.isPatched(corrupt))
    try corrupt.write(to: copy, options: .atomic)
    precondition(!install.ready())
    _ = try ZhuyinRuntime.prepare(install)
    precondition(install.ready() && (try? Data(contentsOf: copy)) == patched)
    try fm.removeItem(at: copy)
    try fm.createSymbolicLink(at: copy, withDestinationURL: source)
    precondition(!install.ready())
    _ = try ZhuyinRuntime.prepare(install)
    precondition(install.ready() && (try? Data(contentsOf: source)) == original)
    precondition(!fm.fileExists(atPath: backup.path))
    let mode = try fm.attributesOfItem(atPath: directory.path)[.posixPermissions] as! NSNumber
    precondition(mode.intValue == 0o555)

    // Older launchers may already have fixed the shared DLL.
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
    try patched.write(to: source, options: .atomic)
    let legacy = ZhuyinRuntime.installation(for: wine, in: cache)!
    precondition(legacy.target != install.target)
    _ = try ZhuyinRuntime.prepare(legacy)
    precondition(legacy.ready() && (try? Data(contentsOf: legacy.target.appendingPathComponent(relative))) == patched)
    precondition((try? Data(contentsOf: source)) == patched && !fm.fileExists(atPath: backup.path))
}

func testZhuyinRuntime(kernelBase: Data, patchedKernelBase: Data) {
    let fm = FileManager.default
    var before = stat()
    before.st_dev = 14
    var after = before
    after.st_dev = 17
    let originalID = ZhuyinRuntime.fileIdentity(before, volumeUUID: "A")
    precondition(originalID == ZhuyinRuntime.fileIdentity(after, volumeUUID: "A"))
    precondition(originalID != ZhuyinRuntime.fileIdentity(after, volumeUUID: "B"))
    precondition(ZhuyinRuntime.fileIdentity(before, volumeUUID: nil) != ZhuyinRuntime.fileIdentity(after, volumeUUID: nil))
    after.st_ino += 1
    precondition(originalID != ZhuyinRuntime.fileIdentity(after, volumeUUID: "A"))
    for module in ZhuyinRuntime.Module.allCases {
        guard let payload = module.payload else { preconditionFailure("Missing \(module.path)") }
        precondition((try? AppRelease.sha256(of: payload)) == module.patchedHash)
    }
    let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let root = temp.appendingPathComponent("CrossOver.app/Contents/SharedSupport/CrossOver")
    let wine = root.appendingPathComponent("bin/wine")
    let cache = temp.appendingPathComponent("private cache")
    let relative = ZhuyinRuntime.Module.input.path
    do {
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }
        let info = root.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Info.plist")
        func version(_ build: String) throws {
            let data = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": Launcher.crossOverID,
                "CFBundleVersion": build], format: .xml, options: 0)
            try data.write(to: info)
        }
        try fm.createSymbolicLink(atPath: root.appendingPathComponent("bin").path,
                                  withDestinationPath: "CrossOver-Hosted Application")
        try fm.createDirectory(at: root.appendingPathComponent("CrossOver-Hosted Application"), withIntermediateDirectories: true)
        for name in ["bin/wine", "bin/wineserver", "lib/wine/x86_64-unix/wine", "lib/wine/x86_64-windows/kernelbase.dll", relative] {
            let file = root.appendingPathComponent(name)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: file)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        try version(ZhuyinRuntime.build)
        precondition(ZhuyinRuntime.installation(for: wine, in: cache) == nil)
        try testPrivateKernelBase(wine: wine, cache: cache, original: kernelBase, patched: patchedKernelBase)
        // Exercise the real supported DLL when CrossOver is installed, using
        // only temporary files. No Wine or game process is started here.
        guard let installed = Launcher.wineURL(),
              ZhuyinRuntime.installation(for: installed)?.modules.contains(.input) == true else { return }
        let original = installed.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(relative)
        try Data(contentsOf: original).write(to: root.appendingPathComponent(relative))
        try version("other")
        precondition(ZhuyinRuntime.supportedSource(for: wine) == nil)
        precondition(ZhuyinRuntime.installation(for: wine, in: cache) == nil)
        try version(ZhuyinRuntime.build)
        precondition(ZhuyinRuntime.supportedSource(for: wine)?.path == root.resolvingSymlinksInPath().path)
        let install = ZhuyinRuntime.installation(for: wine, in: cache)!
        precondition(!install.ready())
        _ = try ZhuyinRuntime.prepare(install)
        let cached = install.target.appendingPathComponent(relative)
        let sourceMask = info.deletingLastPathComponent().appendingPathComponent("Resources/app-icon-roundrect-mask.png")
        let cachedMask = cache.deletingLastPathComponent().appendingPathComponent("Resources/app-icon-roundrect-mask.png")
        try fm.createDirectory(at: sourceMask.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("mask".utf8).write(to: sourceMask)
        _ = try ZhuyinRuntime.prepare(install)
        precondition(fm.contentsEqual(atPath: sourceMask.path, andPath: cachedMask.path))
        try Data("corrupt".utf8).write(to: cachedMask)
        let inode = try fm.attributesOfItem(atPath: cached.path)[.systemFileNumber] as! NSNumber
        _ = try ZhuyinRuntime.prepare(install)
        let next = try fm.attributesOfItem(atPath: cached.path)[.systemFileNumber] as! NSNumber
        precondition(install.ready() && inode == next)
        precondition(fm.contentsEqual(atPath: sourceMask.path, andPath: cachedMask.path))
        let damaged = Data("damaged".utf8)
        try damaged.write(to: cached)
        precondition(!install.ready())
        _ = try ZhuyinRuntime.prepare(install)
        precondition(install.ready() && fm.contentsEqual(atPath: original.path, andPath: root.appendingPathComponent(relative).path))
        let driver = ZhuyinRuntime.Module.dock
        let stockDriver = installed.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(driver.path)
        guard (try? AppRelease.sha256(of: stockDriver)) == driver.originalHash else { return }
        try fm.copyItem(at: stockDriver, to: root.appendingPathComponent(driver.path))
        let both = ZhuyinRuntime.installation(for: wine, in: cache)!
        let dockOnly = ZhuyinRuntime.installation(for: wine, useInput: false, in: cache)!
        precondition(both.modules == [.input, .dock] && dockOnly.modules == [.dock] && both.target != dockOnly.target)
        for item in [both, dockOnly] {
            _ = try ZhuyinRuntime.prepare(item)
            let cachedDriver = item.target.appendingPathComponent(driver.path)
            try damaged.write(to: cachedDriver)
            precondition(!item.ready())
            _ = try ZhuyinRuntime.prepare(item)
            precondition(item.ready())
        }
        precondition(fm.contentsEqual(atPath: dockOnly.target.appendingPathComponent(relative).path, andPath: original.path))
        let video = ZhuyinRuntime.Module.video
        let stockVideo = installed.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(video.path)
        guard (try? AppRelease.sha256(of: stockVideo)) == video.originalHash else { return }
        let localVideo = root.appendingPathComponent(video.path)
        try fm.copyItem(at: stockVideo, to: localVideo)
        let full = ZhuyinRuntime.installation(for: wine, in: cache)!
        precondition(full.modules == [.input, .dock, .video] && full.target != both.target)
        precondition(ZhuyinRuntime.installation(for: wine, useInput: false, in: cache)?.modules == [.dock, .video])
        _ = try ZhuyinRuntime.prepare(full)
        precondition(full.ready() && fm.contentsEqual(atPath: stockVideo.path, andPath: localVideo.path))
        let kernel = root.appendingPathComponent("lib/wine/x86_64-windows/kernelbase.dll")
        try Data("replacement".utf8).write(to: kernel, options: .atomic)
        let changed = ZhuyinRuntime.installation(for: wine, in: cache)!
        precondition(changed.target != full.target && !changed.ready())
        try damaged.write(to: localVideo, options: .atomic)
        precondition(ZhuyinRuntime.installation(for: wine, in: cache)?.modules == [.input, .dock])
    } catch { preconditionFailure("Wine IME fixture: \(error)") }
}

private func testGameExitSnapshotCache() {
    let game = WatchedProcess(pid: 100, startSeconds: 20, startMicroseconds: 1)
    let launcher = WatchedProcess(pid: 200, startSeconds: 19, startMicroseconds: 1)
    let newGame = WatchedProcess(pid: game.pid, startSeconds: 20, startMicroseconds: 2)
    let newLauncher = WatchedProcess(pid: launcher.pid, startSeconds: 19, startMicroseconds: 2)
    let anotherGame = WatchedProcess(pid: 101, startSeconds: 21, startMicroseconds: 0)
    let empty = GameExitSnapshot(games: [], launchers: [])
    let login = GameExitSnapshot(games: [], launchers: [launcher])
    let gameOnly = GameExitSnapshot(games: [game], launchers: [])
    let playing = GameExitSnapshot(games: [game], launchers: [launcher])
    let bothGames = GameExitSnapshot(games: [game, anotherGame], launchers: [launcher])
    var cache = GameExitSnapshotCache()

    func check(_ time: TimeInterval, live: Set<WatchedProcess>, scan: GameExitSnapshot?,
               expect: GameExitSnapshot?, refreshed: Bool, line: UInt = #line) {
        var scans = 0
        let result = cache.read(now: time, isCurrent: live.contains,
                                canReuseLogin: { !live.contains(game) }) { scans += 1; return scan }
        precondition(scans == (refreshed ? 1 : 0), "Unexpected scan count", file: #fileID, line: line)
        precondition(result?.games == expect?.games && result?.launchers == expect?.launchers,
                     "Unexpected snapshot", file: #fileID, line: line)
    }

    check(0, live: [], scan: nil, expect: nil, refreshed: true)
    check(1, live: [], scan: empty, expect: empty, refreshed: true)
    check(2, live: [launcher], scan: login, expect: login, refreshed: true)
    check(3, live: [game], scan: gameOnly, expect: gameOnly, refreshed: true)
    // Cache hits do not extend the deadline. Discover additional games at 30 seconds.
    check(4, live: [game, launcher], scan: playing, expect: gameOnly, refreshed: false)
    check(32.99, live: [game, anotherGame, launcher], scan: bothGames, expect: gameOnly, refreshed: false)
    check(33, live: [game, anotherGame, launcher], scan: bothGames, expect: bothGames, refreshed: true)
    check(34, live: [game, launcher], scan: playing, expect: playing, refreshed: true)
    let replacedGame = GameExitSnapshot(games: [newGame], launchers: [launcher])
    check(35, live: [newGame, launcher], scan: replacedGame, expect: replacedGame, refreshed: true)
    let replacedBoth = GameExitSnapshot(games: [newGame], launchers: [newLauncher])
    check(36, live: [newGame, newLauncher], scan: replacedBoth, expect: replacedGame, refreshed: false)
    // A failed identity check and an inconclusive full scan must discard prior state.
    check(37, live: [], scan: nil, expect: nil, refreshed: true)
    check(38, live: [newGame, newLauncher], scan: replacedBoth, expect: replacedBoth, refreshed: true)
    let idle = GameExitSnapshot(games: [], launchers: [newLauncher])
    check(39, live: [newLauncher], scan: idle, expect: idle, refreshed: true)
    check(40, live: [newLauncher], scan: idle, expect: idle, refreshed: false)
    check(44, live: [newLauncher], scan: idle, expect: idle, refreshed: true)
    check(45, live: [newLauncher, game], scan: gameOnly, expect: gameOnly, refreshed: true)
    check(46, live: [newLauncher], scan: idle, expect: idle, refreshed: true)
    check(47, live: [], scan: empty, expect: empty, refreshed: true)
    check(48, live: [], scan: empty, expect: empty, refreshed: true)
}

private func testGameWindowState() {
    func window(_ id: CGWindowID, pid: pid_t = 101, layer: Int = 0, width: Int = 1320) -> [String: Any] {
        [kCGWindowNumber as String: NSNumber(value: id), kCGWindowLayer as String: NSNumber(value: layer),
         kCGWindowOwnerPID as String: NSNumber(value: pid), kCGWindowBounds as String: ["Width": width, "Height": 774]]
    }
    let other = [window(2, pid: 202), window(3, layer: 3), window(4, width: 150)]
    precondition(GameWindowState.mainWindow(101, in: other) == nil)
    var game = window(1)
    let hidden = GameWindowState.mainWindow(101, in: other + [game])
    precondition(hidden?.id == 1 && hidden?.onScreen == false)
    game[kCGWindowIsOnscreen as String] = true
    precondition(GameWindowState.mainWindow(101, in: [game])?.onScreen == true)
    precondition(GameWindowState.mainWindow(101, in: [game, window(5)]) == nil)
    game.removeValue(forKey: kCGWindowBounds as String)
    precondition(GameWindowState.mainWindow(101, in: [game]) == nil)
}

private func testGameBackgroundLoad() {
    let suite = UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    precondition(GameBackgroundLoad.isEnabled(in: defaults))
    defaults.set(false, forKey: "ReduceBackgroundGameLoad")
    precondition(!GameBackgroundLoad.isEnabled(in: defaults))
    defaults.set(true, forKey: "ReduceBackgroundGameLoad")
    precondition(GameBackgroundLoad.isEnabled(in: defaults))

    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let locks = GameSchedulingLocks(directory: folder)
    let game = WatchedProcess(pid: 101, startSeconds: 100, startMicroseconds: 1)
    let reused = WatchedProcess(pid: 101, startSeconds: 100, startMicroseconds: 2)
    var now: UInt64 = 0, cpu: UInt64 = 0
    var priority: Int32 = 31
    var changes: [Bool] = []
    var fail = false
    var playing: Bool? = false
    func audioOutput(_ pid: pid_t) -> Bool? {
        precondition(pid == game.pid)
        return playing
    }
    var policy: GameBackgroundLoad? = GameBackgroundLoad(interval: 150, locks: locks, audioOutput: audioOutput, read: { _ in
        .init(time: now, cpu: cpu, priority: priority)
    }, apply: { _, lower in
        changes.append(lower)
        return !fail
    })
    func advance(_ dt: UInt64, _ ticks: UInt64, _ target: WatchedProcess = game) {
        now += dt
        cpu += ticks
        policy!.observe(target)
    }
    advance(0, 0)
    advance(150, 224) // below 150%
    advance(300, 750) // stale interval
    advance(100, 250)
    policy!.activated(game.pid)
    advance(50, 125)
    advance(149, 320)
    precondition(changes.isEmpty)
    advance(1, 2)
    policy!.activated(202)
    advance(150, 50)
    precondition(changes == [true])
    fail = true
    policy!.activated(game.pid)
    fail = false
    advance(1, 2) // quick return to the background retries a failed restore
    precondition(changes == [true, false, false])
    policy!.update(nil)
    precondition(changes == [true, false, false])
    changes = []
    advance(0, 0)
    advance(150, 300)
    let busy = open(locks.path(game, "interactive"), O_RDONLY | O_CREAT | O_SHLOCK | O_NONBLOCK, 0o600)
    precondition(busy >= 0 && locks.interactive(game) && !locks.interactive(reused))
    func probe() -> Int32 { open(locks.path(game, "reduced"), O_RDONLY | O_SHLOCK | O_NONBLOCK) }
    precondition(probe() < 0 && errno == EWOULDBLOCK)
    fail = true
    advance(1, 2)
    precondition(probe() < 0 && errno == EWOULDBLOCK)
    fail = false
    advance(1, 2)
    let ready = probe()
    precondition(ready >= 0)
    advance(150, 400)
    advance(150, 400)
    precondition(changes == [true, false, false])
    close(busy)
    advance(1, 2)
    advance(150, 400)
    precondition(changes.count == 3) // the client's second lock is still held
    close(ready)
    policy!.reset()
    advance(1, 2)
    advance(149, 400)
    precondition(changes.count == 3)
    advance(1, 2)
    policy!.reset()
    precondition(changes.suffix(2) == [true, false])
    changes = []
    priority = 4
    advance(150, 500)
    advance(150, 500)
    policy!.reset()
    precondition(changes.isEmpty) // leave existing background policies alone
    priority = 31
    advance(0, 0)
    advance(150, 225)
    advance(150, 500, reused)
    precondition(changes == [true]) // do not restore a reused PID
    advance(150, 225, reused)
    policy!.update(GameExitSnapshot(games: [game, reused], launchers: []))
    precondition(changes == [true, true, false])

    // The game can start audio without being activated. Restore even if a
    // prior attempt failed, then require a full quiet interval before lowering.
    changes = []
    advance(0, 0)
    playing = true
    advance(150, 400)
    advance(150, 400)
    playing = false
    advance(1, 2)
    advance(149, 400)
    precondition(changes.isEmpty)
    advance(1, 2)
    precondition(changes == [true])
    playing = true
    fail = true
    advance(1, 2)
    precondition(probe() < 0 && errno == EWOULDBLOCK)
    fail = false
    advance(1, 2)
    let released = probe()
    precondition(released >= 0 && changes == [true, false, false])
    close(released)
    playing = false
    advance(1, 2)
    advance(150, 400)
    playing = nil // HAL unavailable: restore and keep normal scheduling
    advance(1, 2)
    advance(150, 400)
    advance(150, 400)
    precondition(changes == [true, false, false, true, false])
    playing = false
    changes = []
    fail = true
    advance(0, 0)
    advance(150, 400)
    policy!.reset()
    precondition(changes == [true])
    fail = false
    advance(0, 0)
    advance(150, 400)
    policy = nil
    precondition(changes == [true, true, false])

    // macOS can leave the game active throughout a minimize/restore cycle.
    changes = []
    var checks = 0
    let dock = GameBackgroundLoad(interval: 15, locks: locks, audioOutput: audioOutput, read: { _ in
        .init(time: now, cpu: now * 2, priority: 31)
    }, apply: { _, lower in changes.append(lower); return true })
    func tick(_ time: UInt64, minimized: Bool, front: Bool? = true, target: WatchedProcess = game) {
        now = time
        dock.update(GameExitSnapshot(games: [target], launchers: []), now: Double(time),
                    foreground: { _ in front }, minimized: { pid in
            precondition(pid == target.pid)
            checks += 1
            return minimized
        })
    }
    tick(0, minimized: false)
    tick(1, minimized: false)
    tick(4, minimized: false)
    precondition(checks == 1 && changes.isEmpty)
    tick(5, minimized: true)
    tick(19, minimized: true)
    precondition(changes.isEmpty)
    tick(20, minimized: true)
    precondition(changes == [true])
    tick(21, minimized: false) // no activation event
    precondition(changes == [true, false])
    tick(22, minimized: true, target: reused) // no cache across process lifetimes
    tick(37, minimized: true, target: reused)
    precondition(changes == [true, false, true])
    tick(38, minimized: true, front: nil, target: reused)
    precondition(changes.last == false)
    let previousChecks = checks
    tick(39, minimized: false, front: false)
    tick(54, minimized: false, front: false)
    precondition(checks == previousChecks && changes.last == true)
    dock.activated(game.pid)
    precondition(changes.last == false)
    changes = []
    playing = true
    tick(55, minimized: true)
    tick(70, minimized: true)
    precondition(changes.isEmpty)
    playing = false
    tick(71, minimized: true)
    tick(86, minimized: true)
    playing = true
    tick(87, minimized: false, front: false)
    precondition(changes == [true, false])

    // The Metal path uses only the live reservation, even during audio
    // playback or below the old process-wide CPU threshold.
    let frames = GameBackgroundLoad(mode: .frameRate, interval: 15, locks: locks,
        audioOutput: { _ in preconditionFailure("frame pacing must not require Core Audio") },
        read: { _ in .init(time: now, cpu: now / 2, priority: 31) },
        apply: { _, _ in preconditionFailure("frame pacing must not adjust process priority") })
    func frameTick(_ t: UInt64, limited: Bool, front: Bool = false, mini: Bool = false) {
        now = t
        frames.update(GameExitSnapshot(games: [game], launchers: []), now: Double(t),
                      foreground: { _ in front }, minimized: { _ in mini })
        let fd = probe()
        if limited { precondition(fd < 0 && errno == EWOULDBLOCK) }
        else { precondition(fd >= 0); close(fd) }
    }
    frameTick(0, limited: false)
    frameTick(14, limited: false)
    frameTick(15, limited: true)
    let request = open(locks.path(game, "interactive"), O_RDONLY | O_SHLOCK | O_NONBLOCK)
    precondition(request >= 0)
    frameTick(16, limited: false)
    frameTick(31, limited: false)
    close(request)
    frameTick(32, limited: false)
    frameTick(46, limited: false)
    frameTick(47, limited: true)
    frames.activated(game.pid)
    frameTick(48, limited: false, front: true, mini: true)
    frameTick(63, limited: true, front: true, mini: true)
    frameTick(64, limited: false, front: true)
    frameTick(65, limited: false)
    frameTick(80, limited: true)
    frames.update(nil)
    let unlocked = probe()
    precondition(unlocked >= 0)
    close(unlocked)
}

private func testGameExitMonitorTimers() {
    let bottle = NexonBottle(directory: URL(fileURLWithPath: "/fixture/bottle"), programFiles: "Program Files")
    var monitor: GameExitMonitor? = GameExitMonitor(bottle: bottle, wine: URL(fileURLWithPath: "/fixture/bin/wine"))
    monitor!.start(onGame: {}, onFinish: {})
    let first = monitor!.timer!
    precondition(first.isValid)
    monitor!.start(onGame: {}, onFinish: {})
    let second = monitor!.timer!
    precondition(!first.isValid && second.isValid)
    monitor!.stop()
    precondition(!second.isValid && monitor!.timer == nil)
    monitor!.start(onGame: {}, onFinish: {})
    let last = monitor!.timer!
    precondition(last.isValid)
    monitor = nil
    precondition(!last.isValid)
}

func testWindowServerTrend() {
    typealias Reading = WindowServerTrend.Reading
    precondition(Reading.parse("PID MEM COMMAND\n2 500K distnoted\n633 768M WindowServer\n") == Reading(pid: 633, mib: 768))
    precondition(Reading.parse("22 4.25G WindowServer") == Reading(pid: 22, mib: 4352))
    for text in ["", "22 ??? WindowServer", "22 4G Another", "22 nanG WindowServer", "22 4G WindowServer\n33 5G WindowServer"] {
        precondition(Reading.parse(text) == nil)
    }
    func detects(_ values: [Double], restart: Bool = false, gap: Bool = false, missing: Bool = false) -> Bool {
        var trend = WindowServerTrend()
        var warned = false
        for (i, mib) in values.enumerated() {
            let reading = Reading(pid: restart && i >= 3 ? 45 : 44, mib: mib)
            warned = trend.add(missing && i == 3 ? nil : reading, at: Double(i * 60 + (gap && i >= 3 ? 60 : 0)))
        }
        return warned
    }
    let rising: [Double] = [3100, 3250, 3600, 3800, 3980, 4264]
    precondition(detects(rising))
    precondition(!detects(rising, restart: true) && !detects(rising, gap: true) && !detects(rising, missing: true))
    precondition(!detects([1800, 2000, 2200, 2600, 2800, 3200]))
    precondition(!detects([3000, 4500, 4500, 4500, 4500, 4500]))
    precondition(!detects(Array(repeating: 72704, count: 60)))
    precondition(detects([65, 66, 66, 67, 68, 69].map { Double($0) * 1024 }))
}

func testGameExitTracker() {
    testWindowServerTrend()
    testGameWindowState()
    testGameBackgroundLoad()
    testGameExitMonitorTimers()
    testGameExitSnapshotCache()
    testLegacyNexonInvocation()
    testPreviousWineSession()
    let game = WatchedProcess(pid: 101, startSeconds: 100, startMicroseconds: 1)
    let replacement = WatchedProcess(pid: 102, startSeconds: 110, startMicroseconds: 1)
    let launcher = WatchedProcess(pid: 201, startSeconds: 90, startMicroseconds: 1)
    let otherLauncher = WatchedProcess(pid: 202, startSeconds: 90, startMicroseconds: 1)
    let empty = GameExitSnapshot(games: [], launchers: [])
    let launcherOnly = GameExitSnapshot(games: [], launchers: [launcher])
    let playing = GameExitSnapshot(games: [game], launchers: [launcher])
    let playingAgain = GameExitSnapshot(games: [replacement], launchers: [launcher])
    precondition(launcherOnly.soleIdleLauncher == launcher)
    precondition(playing.soleIdleLauncher == nil && empty.soleIdleLauncher == nil)
    precondition(GameExitSnapshot(games: [], launchers: [launcher, otherLauncher]).soleIdleLauncher == nil)

    var focus = GameFocusRecovery()
    let twoGames = GameExitSnapshot(games: [game, replacement], launchers: [launcher])
    precondition(!focus.shouldStart(for: nil) && !focus.shouldStart(for: launcherOnly))
    precondition(!focus.shouldStart(for: twoGames) && focus.shouldStart(for: playing))
    precondition(!focus.shouldStart(for: playing) && !focus.shouldStart(for: nil))
    precondition(!focus.shouldStart(for: empty) && !focus.shouldStart(for: playing))
    precondition(focus.shouldStart(for: playingAgain) && !focus.shouldStart(for: playingAgain))
    let reused = WatchedProcess(pid: replacement.pid, startSeconds: 111, startMicroseconds: 1)
    precondition(focus.shouldStart(for: GameExitSnapshot(games: [reused], launchers: [])))

    func expect(_ tracker: inout GameExitTracker, _ snapshot: GameExitSnapshot?, at time: TimeInterval,
                finished: Bool, stillRunning: Set<WatchedProcess> = [], file: StaticString = #fileID, line: UInt = #line) {
        let result = tracker.finished(snapshot, now: time, hasExited: { !stillRunning.contains($0) })
        precondition(result == finished, "Unexpected monitor state at time \(time)", file: file, line: line)
    }

    var idle = GameExitTracker(now: 0)
    expect(&idle, empty, at: 44, finished: false)
    expect(&idle, empty, at: 45, finished: true)
    var signIn = GameExitTracker(now: 0)
    expect(&signIn, launcherOnly, at: 10, finished: false)
    expect(&signIn, launcherOnly, at: 54, finished: false)
    expect(&signIn, empty, at: 98, finished: false)
    expect(&signIn, empty, at: 99, finished: true)

    // Only the monitor finishes. Nexon can remain open in the Dock after the game exits.
    var closing = GameExitTracker(now: 0)
    expect(&closing, playing, at: 1, finished: false)
    expect(&closing, launcherOnly, at: 2, finished: false)
    expect(&closing, launcherOnly, at: 7.9, finished: false)
    expect(&closing, launcherOnly, at: 8, finished: true)

    var relaunch = GameExitTracker(now: 0)
    expect(&relaunch, playing, at: 1, finished: false)
    expect(&relaunch, launcherOnly, at: 2, finished: false)
    expect(&relaunch, playingAgain, at: 7, finished: false)
    expect(&relaunch, launcherOnly, at: 8, finished: false, stillRunning: [replacement])
    expect(&relaunch, launcherOnly, at: 13, finished: false)
    expect(&relaunch, launcherOnly, at: 19, finished: true)

    // A process missing from a scan can still be alive during a handoff.
    var overlap = GameExitTracker(now: 0)
    expect(&overlap, twoGames, at: 1, finished: false)
    expect(&overlap, playingAgain, at: 2, finished: false, stillRunning: [game])
    expect(&overlap, empty, at: 3, finished: false, stillRunning: [game])
    expect(&overlap, empty, at: 9, finished: false)
    expect(&overlap, empty, at: 15, finished: true)

    // PID reuse must not make every exit scan revisit the entire history.
    var cycling = GameExitTracker(now: 0)
    for n in 1...256 {
        let identity = WatchedProcess(pid: game.pid, startSeconds: UInt64(n), startMicroseconds: 0)
        expect(&cycling, GameExitSnapshot(games: [identity], launchers: []), at: Double(n), finished: false)
    }
    var checked = [WatchedProcess]()
    precondition(!cycling.finished(empty, now: 257, hasExited: { checked.append($0); return true }))
    precondition(checked == [WatchedProcess(pid: game.pid, startSeconds: 256, startMicroseconds: 0)])

    var missing = GameExitTracker(now: 0)
    expect(&missing, playing, at: 1, finished: false)
    expect(&missing, launcherOnly, at: 2, finished: false)
    expect(&missing, nil, at: 8, finished: false)
    expect(&missing, launcherOnly, at: 9, finished: false)
    expect(&missing, launcherOnly, at: 15, finished: true)

    var timeout = GameExitTracker(now: 0)
    expect(&timeout, playing, at: 1, finished: false)
    expect(&timeout, nil, at: 45.9, finished: false)
    expect(&timeout, nil, at: 46, finished: true)
}

private func testPreviousWineSession() {
    let bottle = NexonBottle(directory: URL(fileURLWithPath: "/fixture/Bottle"), programFiles: "Program Files (x86)")
    let server = WatchedProcess(pid: 10, startSeconds: 100, startMicroseconds: 5)
    let previous = PreviousWineSession(server: server, login: 200, inode: 0x1be2b8)
    precondition(previous.predatesLogin(server))
    for seconds: UInt64 in [0, 200, 201] {
        precondition(!previous.predatesLogin(WatchedProcess(pid: 11, startSeconds: seconds, startMicroseconds: 0)))
    }

    let debug = "-all,err+sync"
    precondition(Launcher.arguments(bottle: bottle, url: Launcher.gameURL, diagnoseSync: true).contains(debug))
    precondition(!Launcher.arguments(bottle: bottle, url: Launcher.gameURL).contains(debug))
    for url in ["nxl://login/callback", "nxl://play/59826?ticket=fixture", "nxl://play/other"] {
        precondition(!Launcher.arguments(bottle: bottle, url: url, diagnoseSync: true).contains(debug))
    }
    func matches(_ output: String, status: Int32 = 1, reason: Process.TerminationReason = .exit) -> Bool {
        guard let file = previous.diagnosticFile() else { preconditionFailure("Could not create anonymous diagnostic file") }
        do { try file.write(contentsOf: Data(output.utf8)) } catch { preconditionFailure("Failed to write fixture") }
        return previous.missingSyncService(status: status, reason: reason, diagnostics: file)
    }
    let error = "08ac:err:sync:msync_init Failed bootstrap_look_up for wine-1be2b8-msync"
    precondition(matches("warning\n" + error + "\r\n"))
    precondition(!matches(error, status: 0) && !matches(error, status: 2) && !matches(error, reason: .uncaughtSignal))
    precondition(!matches("") && !matches("wine: permission denied"))
    precondition(!matches(error.replacingOccurrences(of: "1be2b8", with: "1be2b9")))
    precondition(!matches("unrelated " + error) && !matches(error + "-other"))
    precondition(!matches(String(repeating: "x", count: 10000) + "\n" + error))

    let wine = URL(fileURLWithPath: "/fixture/bin/wine")
    var results = [NexonStartupRecovery.Result]()
    func recovery(mayRestart: Bool) -> NexonStartupRecovery {
        NexonStartupRecovery(bottle: bottle, wine: wine,
                             processes: GameExitProcesses(bottle: bottle, wine: wine), mayRestart: mayRestart) {
            results.append($0)
        }
    }
    let cancelled = recovery(mayRestart: true)
    cancelled.start()
    cancelled.cancel()
    cancelled.recoverDisconnectedSession(previous)
    precondition(results.isEmpty)
    let retry = recovery(mayRestart: false)
    retry.recoverDisconnectedSession(previous)
    retry.recoverDisconnectedSession(previous)
    precondition(results == [.disconnected])
}

private func testLegacyNexonInvocation() {
    let bottle = NexonBottle(directory: URL(fileURLWithPath: "/fixture/Bottle"), programFiles: "Program Files (x86)")
    let legacy = [bottle.windowsClient, bottle.windowsFrontEnd, ""]
    let compatible = [bottle.windowsClient] + Launcher.flags + ["--nxl=fixture", bottle.windowsFrontEnd, ""]
    func buffer(for arguments: [String], environment: [String] = ["WINEPREFIX=/fixture/Bottle"]) -> Data {
        var count = Int32(arguments.count)
        var data = withUnsafeBytes(of: &count) { Data($0) }
        data.append(contentsOf: "/path/to/wine".utf8)
        data.append(contentsOf: [0, 0, 0])
        for item in arguments + environment {
            data.append(contentsOf: item.utf8)
            data.append(0)
        }
        return data
    }
    func matches(_ data: Data) -> Bool {
        data.withUnsafeBytes { NexonClientInvocation.isLegacy($0, bottle: bottle) }
    }

    precondition(matches(buffer(for: legacy)))
    precondition(matches(buffer(for: legacy, environment: Launcher.flags + ["WINEPREFIX=/fixture/Bottle/"])))
    precondition(!matches(buffer(for: legacy, environment: [])))
    precondition(!matches(buffer(for: legacy, environment: ["WINEPREFIX=/fixture/Other"])))
    precondition(!matches(buffer(for: legacy, environment: ["WINEPREFIX=Bottle"])))
    precondition(!matches(buffer(for: compatible)))
    let play = [bottle.windowsClient] + Launcher.flags + ["--nxl=" + Launcher.gameURL, bottle.windowsFrontEnd, ""]
    func startup(_ argv: [String], disconnected: Bool = false) -> NexonStartupMember? {
        buffer(for: argv, environment: ["WINEPREFIX=/fixture/Bottle", "--nxl=" + Launcher.gameURL]).withUnsafeBytes {
            guard let args = WineProcessArguments($0), args.winePrefix == "/fixture/Bottle" else { return nil }
            return NexonStartupMember.classify(args, bottle: bottle, disconnected: disconnected)
        }
    }
    precondition(startup(play) == .play && startup(legacy) == .busy)
    let gamePath = #"C:\Nexon\Library\MabinogiMobile_TW\appdata\MabinogiMobile.exe"#
    for first in [gamePath, "MabinogiMobile.exe", "nexon_runtime.exe", "nexon_updater.exe", bottle.windowsClient] {
        buffer(for: [first, gamePath, ""]).withUnsafeBytes {
            precondition(WineProcessArguments($0)?.runsTaiwanGame == (first == gamePath || first == "MabinogiMobile.exe"))
        }
    }
    for other in ["nxl://login/fixture", "nxl://play/59826?ticket=fixture", "nxl://play/other"] {
        precondition(startup([bottle.windowsClient] + Launcher.flags + ["--nxl=" + other, bottle.windowsFrontEnd, ""]) == .busy)
    }
    for program in ["nexon_runtime.exe", "nexon_updater.exe", "notepad.exe", "MabinogiMobile.exe"] {
        precondition(startup([program, ""]) == .busy)
    }
    precondition(startup([bottle.windowsClient, "--type=renderer", ""]) == .busy)
    let console = #"C:\windows\system32\conhost.exe"#
    for helper in [[bottle.windowsClient, "--type=renderer", ""], [bottle.windowsClient, "--type=utility", ""],
                   [bottle.windowsRuntime, "123", "fixture", ""], [console, "--server", "0x10", "--headless", ""]] {
        precondition(startup(helper) == .busy && startup(helper, disconnected: true) == .service)
    }
    for busy in [legacy, [gamePath, ""], ["MabinogiMobile.exe", ""], ["nexon_updater.exe", ""],
                 [console, "--server", "0x10", ""], ["notepad.exe", ""],
                 [bottle.windowsClient, "--type=renderer", "--nxl=nxl://login/callback", ""],
                 [bottle.windowsClient, "--type=unknown", ""], [bottle.windowsClient, "--nxl=nxl://play/other", ""]] {
        precondition(startup(busy, disconnected: true) == .busy)
    }
    let explorer = #"C:\windows\system32\explorer.exe"#
    precondition(startup([explorer, "/desktop", ""]) == .service && startup([explorer, "C:\\", ""]) == .busy)
    let shutdown = ["wineboot.exe", "--end-session", "--shutdown", ""]
    precondition(startup(shutdown) == .busy)
    let server = WatchedProcess(pid: 10, startSeconds: 1, startMicroseconds: 0)
    let client = WatchedProcess(pid: 11, startSeconds: 2, startMicroseconds: 0)
    let idle = NexonStartupSnapshot(server: server, clients: [client: 3])
    precondition(idle != NexonStartupSnapshot(server: server, clients: [client: 4]))
    precondition(!matches(buffer(for: [bottle.windowsClient, bottle.windowsFrontEnd, Launcher.flags[0]])))
    precondition(!matches(buffer(for: [bottle.windowsClient, "--type=renderer", ""])))
    precondition(!matches(buffer(for: ["nexon_client.exe", bottle.windowsFrontEnd, ""])))
    precondition(!matches(buffer(for: [bottle.windowsClient, "front_end", ""])))
    precondition(!matches(buffer(for: [bottle.windowsClient, bottle.windowsFrontEnd])))
    precondition(!matches(buffer(for: legacy, environment: []).dropLast()))
    precondition(!matches(Data()))

    let files = FileManager.default
    let fixture = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let actual = fixture.appendingPathComponent("actual", isDirectory: true)
    let alias = fixture.appendingPathComponent("alias", isDirectory: true)
    defer { try? files.removeItem(at: fixture) }
    do {
        try files.createDirectory(at: actual, withIntermediateDirectories: true)
        try files.createSymbolicLink(at: alias, withDestinationURL: actual)
        let aliasedBottle = NexonBottle(directory: alias, programFiles: bottle.programFiles)
        try files.createDirectory(at: aliasedBottle.clientDirectory, withIntermediateDirectories: true)
        try Data([0x4D, 0x5A]).write(to: aliasedBottle.executable)
        let processes = GameExitProcesses(bottle: aliasedBottle, wine: URL(fileURLWithPath: "/fixture/bin/wine"))
        let expired = WatchedProcess(pid: getpid(), startSeconds: 0, startMicroseconds: 0)
        precondition(!processes.isDedicatedGameBottle())
        precondition(processes.canRelaunchAfterLegacyQuit(expired))
        let library = alias.appendingPathComponent("drive_c/Nexon/Library", isDirectory: true)
        try files.createDirectory(at: library.appendingPathComponent("Another game"), withIntermediateDirectories: true)
        precondition(!processes.canRelaunchAfterLegacyQuit(expired))
    } catch {
        preconditionFailure("Legacy launcher scope fixture could not be prepared: \(error.localizedDescription)")
    }
}

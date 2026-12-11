import Darwin
import Foundation

func testZhuyinRuntime() {
    let fm = FileManager.default
    let payload = Bundle.main.url(forResource: "WineIME", withExtension: "dll")!
    precondition((try? AppRelease.sha256(of: payload)) == ZhuyinRuntime.Module.input.patchedHash)
    let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let root = temp.appendingPathComponent("CrossOver.app/Contents/SharedSupport/CrossOver")
    let wine = root.appendingPathComponent("bin/wine")
    let cache = temp.appendingPathComponent("private cache")
    let relative = "lib/wine/x86_64-windows/imm32.dll"
    do {
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }
        let info = root.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Info.plist")
        func version(_ build: String) throws {
            let data = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": Launcher.crossOverID,
                "CFBundleVersion": build], format: .xml, options: 0)
            try data.write(to: info)
        }
        for name in ["bin/wine", "lib/wine/x86_64-unix/wine", "lib/wine/x86_64-windows/kernelbase.dll", relative] {
            let file = root.appendingPathComponent(name)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: file)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        try version(ZhuyinRuntime.build)
        precondition(ZhuyinRuntime.installation(for: wine, in: cache) == nil)
        // Exercise the real supported DLL when CrossOver is installed, using
        // only temporary files. No Wine or game process is started here.
        guard let installed = Launcher.wineURL(), ZhuyinRuntime.installation(for: installed) != nil else { return }
        let original = installed.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(relative)
        try Data(contentsOf: original).write(to: root.appendingPathComponent(relative))
        try version("other")
        precondition(ZhuyinRuntime.installation(for: wine, in: cache) == nil)
        try version(ZhuyinRuntime.build)
        let install = ZhuyinRuntime.installation(for: wine, in: cache)!
        precondition(!install.ready())
        _ = try ZhuyinRuntime.prepare(install)
        let cached = install.target.appendingPathComponent(relative)
        let inode = try fm.attributesOfItem(atPath: cached.path)[.systemFileNumber] as! NSNumber
        _ = try ZhuyinRuntime.prepare(install)
        let next = try fm.attributesOfItem(atPath: cached.path)[.systemFileNumber] as! NSNumber
        precondition(install.ready() && inode == next)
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
        let result = cache.read(now: time, isCurrent: live.contains) { scans += 1; return scan }
        precondition(scans == (refreshed ? 1 : 0), "Unexpected scan count", file: #fileID, line: line)
        precondition(result?.games == expect?.games && result?.launchers == expect?.launchers,
                     "Unexpected snapshot", file: #fileID, line: line)
    }

    check(0, live: [], scan: nil, expect: nil, refreshed: true)
    check(1, live: [], scan: empty, expect: empty, refreshed: true)
    check(2, live: [launcher], scan: login, expect: login, refreshed: true)
    check(3, live: [game], scan: gameOnly, expect: gameOnly, refreshed: true)
    // Cache hits do not extend the deadline. Discover later launchers and games at 30 seconds.
    check(4, live: [game, launcher], scan: playing, expect: gameOnly, refreshed: false)
    check(32.99, live: [game, anotherGame, launcher], scan: bothGames, expect: gameOnly, refreshed: false)
    check(33, live: [game, anotherGame, launcher], scan: bothGames, expect: bothGames, refreshed: true)
    check(34, live: [game, launcher], scan: playing, expect: playing, refreshed: true)
    let replacedGame = GameExitSnapshot(games: [newGame], launchers: [launcher])
    check(35, live: [newGame, launcher], scan: replacedGame, expect: replacedGame, refreshed: true)
    let replacedBoth = GameExitSnapshot(games: [newGame], launchers: [newLauncher])
    check(36, live: [newGame, newLauncher], scan: replacedBoth, expect: replacedBoth, refreshed: true)
    // A failed identity check and an inconclusive full scan must discard prior state.
    check(37, live: [newGame], scan: nil, expect: nil, refreshed: true)
    check(38, live: [newGame, newLauncher], scan: replacedBoth, expect: replacedBoth, refreshed: true)
    let idle = GameExitSnapshot(games: [], launchers: [newLauncher])
    check(39, live: [newLauncher], scan: idle, expect: idle, refreshed: true)
    check(40, live: [newLauncher], scan: idle, expect: idle, refreshed: true)
    check(41, live: [], scan: empty, expect: empty, refreshed: true)
    check(42, live: [], scan: empty, expect: empty, refreshed: true)
}

func testGameExitTracker() {
    testGameExitSnapshotCache()
    testLegacyNexonInvocation()
    let game = WatchedProcess(pid: 101, startSeconds: 100, startMicroseconds: 1)
    let replacement = WatchedProcess(pid: 102, startSeconds: 110, startMicroseconds: 1)
    let launcher = WatchedProcess(pid: 201, startSeconds: 90, startMicroseconds: 1)
    let reusedLauncherPID = WatchedProcess(pid: 201, startSeconds: 90, startMicroseconds: 2)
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
                _ expected: GameExitTracker.Action, stillRunning: Set<WatchedProcess> = [],
                cleanupAllowed: Bool = true, file: StaticString = #fileID, line: UInt = #line) {
        let action = tracker.advance(snapshot, now: time, hasExited: { !stillRunning.contains($0) },
                                     permitsCleanup: { cleanupAllowed })
        precondition(action == expected, "At time \(time), expected \(expected), got \(action)", file: file, line: line)
    }

    // An idle request expires. An open launcher may be waiting for sign-in or a download.
    var idle = GameExitTracker(now: 0)
    expect(&idle, empty, at: 44, .wait)
    expect(&idle, empty, at: 45, .finish)
    var signIn = GameExitTracker(now: 0)
    expect(&signIn, launcherOnly, at: 10, .wait)
    expect(&signIn, launcherOnly, at: 54, .wait)
    expect(&signIn, launcherOnly, at: 98, .wait)
    expect(&signIn, empty, at: 142, .wait)
    expect(&signIn, empty, at: 143, .finish)

    // Observe a game before arming cleanup. Escalate only after both grace periods.
    var closing = GameExitTracker(now: 0)
    expect(&closing, playing, at: 1, .wait)
    expect(&closing, launcherOnly, at: 2, .wait)
    expect(&closing, launcherOnly, at: 7.9, .wait)
    expect(&closing, launcherOnly, at: 8, .quit(launcher))
    expect(&closing, launcherOnly, at: 12.9, .wait)
    expect(&closing, launcherOnly, at: 13, .forceQuit(launcher))
    expect(&closing, launcherOnly, at: 16.9, .wait)
    expect(&closing, launcherOnly, at: 17, .finish)

    var graceful = GameExitTracker(now: 0)
    expect(&graceful, playing, at: 1, .wait)
    expect(&graceful, launcherOnly, at: 2, .wait)
    expect(&graceful, launcherOnly, at: 8, .quit(launcher))
    expect(&graceful, empty, at: 9, .finish)

    // A replacement game seen before or after a quit cancels the previous exit timers.
    var beforeQuit = GameExitTracker(now: 0)
    expect(&beforeQuit, playing, at: 1, .wait)
    expect(&beforeQuit, launcherOnly, at: 2, .wait)
    expect(&beforeQuit, playingAgain, at: 7, .wait)
    expect(&beforeQuit, launcherOnly, at: 8, .wait)
    expect(&beforeQuit, launcherOnly, at: 13.9, .wait)
    expect(&beforeQuit, launcherOnly, at: 14, .quit(launcher))

    var afterQuit = GameExitTracker(now: 0)
    expect(&afterQuit, playing, at: 1, .wait)
    expect(&afterQuit, launcherOnly, at: 2, .wait)
    expect(&afterQuit, launcherOnly, at: 8, .quit(launcher))
    expect(&afterQuit, playingAgain, at: 9, .wait)
    expect(&afterQuit, launcherOnly, at: 13, .wait, stillRunning: [replacement])
    expect(&afterQuit, launcherOnly, at: 14, .wait)
    expect(&afterQuit, launcherOnly, at: 20, .quit(launcher))

    // Cleanup requires one launcher seen with the game, and an unshared, verified scope.
    var unknownLauncher = GameExitTracker(now: 0)
    expect(&unknownLauncher, GameExitSnapshot(games: [game], launchers: []), at: 1, .wait)
    expect(&unknownLauncher, launcherOnly, at: 2, .wait)
    expect(&unknownLauncher, launcherOnly, at: 8, .finish)

    var ambiguous = GameExitTracker(now: 0)
    expect(&ambiguous, playing, at: 1, .wait)
    expect(&ambiguous, launcherOnly, at: 2, .wait)
    expect(&ambiguous, GameExitSnapshot(games: [], launchers: [launcher, otherLauncher]), at: 8, .finish)

    var sharedScope = GameExitTracker(now: 0)
    expect(&sharedScope, playing, at: 1, .wait, cleanupAllowed: false)
    expect(&sharedScope, launcherOnly, at: 2, .wait, cleanupAllowed: false)
    expect(&sharedScope, launcherOnly, at: 8, .finish, cleanupAllowed: false)

    var reusedPID = GameExitTracker(now: 0)
    expect(&reusedPID, playing, at: 1, .wait)
    expect(&reusedPID, launcherOnly, at: 2, .wait)
    expect(&reusedPID, launcherOnly, at: 8, .quit(launcher))
    expect(&reusedPID, GameExitSnapshot(games: [], launchers: [reusedLauncherPID]), at: 13, .finish)

    // Unknown snapshots break the evidence chain and cannot cause a force-quit.
    var unavailable = GameExitTracker(now: 0)
    expect(&unavailable, playing, at: 1, .wait)
    expect(&unavailable, launcherOnly, at: 2, .wait)
    expect(&unavailable, nil, at: 8, .wait)
    expect(&unavailable, launcherOnly, at: 9, .wait)
    expect(&unavailable, launcherOnly, at: 15, .quit(launcher))
    expect(&unavailable, nil, at: 20, .wait)
    expect(&unavailable, launcherOnly, at: 21, .wait)
    expect(&unavailable, launcherOnly, at: 26.9, .wait)
    expect(&unavailable, launcherOnly, at: 27, .forceQuit(launcher))

    var unavailableTooLong = GameExitTracker(now: 0)
    expect(&unavailableTooLong, playing, at: 1, .wait)
    expect(&unavailableTooLong, launcherOnly, at: 2, .wait)
    expect(&unavailableTooLong, launcherOnly, at: 8, .quit(launcher))
    expect(&unavailableTooLong, nil, at: 52.9, .wait)
    expect(&unavailableTooLong, nil, at: 53, .finish)

    var missingMapping = GameExitTracker(now: 0)
    expect(&missingMapping, playing, at: 1, .wait)
    expect(&missingMapping, launcherOnly, at: 2, .wait, stillRunning: [game])
    expect(&missingMapping, launcherOnly, at: 60, .wait, stillRunning: [game])
    expect(&missingMapping, launcherOnly, at: 61, .wait)
    expect(&missingMapping, launcherOnly, at: 66.9, .wait)
    expect(&missingMapping, launcherOnly, at: 67, .quit(launcher))
}

private func testLegacyNexonInvocation() {
    let bottle = NexonBottle(directory: URL(fileURLWithPath: "/fixture/Bottle"), programFiles: "Program Files (x86)")
    let legacy = [bottle.windowsClient, bottle.windowsFrontEnd, ""]
    let compatible = [bottle.windowsClient] + Launcher.flags + ["--nxl=fixture", bottle.windowsFrontEnd, ""]
    func buffer(for arguments: [String], environment: [String] = []) -> Data {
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
    precondition(matches(buffer(for: legacy, environment: Launcher.flags)))
    precondition(!matches(buffer(for: compatible)))
    let play = [bottle.windowsClient] + Launcher.flags + ["--nxl=" + Launcher.gameURL, bottle.windowsFrontEnd, ""]
    func startup(_ argv: [String], shutdown: Bool = false) -> NexonStartupMember? {
        buffer(for: argv, environment: ["WINEPREFIX=/fixture/Bottle", "--nxl=" + Launcher.gameURL]).withUnsafeBytes {
            guard let args = WineProcessArguments($0), args.winePrefix == "/fixture/Bottle" else { return nil }
            return NexonStartupMember.classify(args, bottle: bottle, allowShutdown: shutdown)
        }
    }
    precondition(startup(play) == .play && startup(legacy) == .busy)
    for other in ["nxl://login/fixture", "nxl://play/59826?ticket=fixture", "nxl://play/other"] {
        precondition(startup([bottle.windowsClient] + Launcher.flags + ["--nxl=" + other, bottle.windowsFrontEnd, ""]) == .busy)
    }
    for program in ["nexon_runtime.exe", "nexon_updater.exe", "notepad.exe", "MabinogiMobile.exe"] {
        precondition(startup([program, ""]) == .busy)
    }
    precondition(startup([bottle.windowsClient, "--type=renderer", ""]) == .busy)
    let explorer = #"C:\windows\system32\explorer.exe"#
    precondition(startup([explorer, "/desktop", ""]) == .service && startup([explorer, "C:\\", ""]) == .busy)
    let shutdown = ["wineboot.exe", "--end-session", "--shutdown", ""]
    precondition(startup(shutdown) == .busy && startup(shutdown, shutdown: true) == .service)
    let server = WatchedProcess(pid: 10, startSeconds: 1, startMicroseconds: 0)
    let client = WatchedProcess(pid: 11, startSeconds: 2, startMicroseconds: 0)
    let reused = WatchedProcess(pid: 11, startSeconds: 3, startMicroseconds: 0)
    let idle = NexonStartupSnapshot(server: server, clients: [client: 3])
    precondition(idle != NexonStartupSnapshot(server: server, clients: [client: 4]))
    precondition(NexonStartupSnapshot(server: server).canFinishShutdown(of: idle))
    precondition(!NexonStartupSnapshot(server: server, clients: [reused: 3]).canFinishShutdown(of: idle))
    precondition(!NexonStartupSnapshot(server: reused).canFinishShutdown(of: idle))
    precondition(!matches(buffer(for: [bottle.windowsClient, bottle.windowsFrontEnd, Launcher.flags[0]])))
    precondition(!matches(buffer(for: [bottle.windowsClient, "--type=renderer", ""])))
    precondition(!matches(buffer(for: ["nexon_client.exe", bottle.windowsFrontEnd, ""])))
    precondition(!matches(buffer(for: [bottle.windowsClient, "front_end", ""])))
    precondition(!matches(buffer(for: [bottle.windowsClient, bottle.windowsFrontEnd])))
    precondition(!matches(buffer(for: legacy).dropLast()))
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
        precondition(!processes.permitsCleanup())
        precondition(processes.canRelaunchAfterLegacyQuit(expired))
        let library = alias.appendingPathComponent("drive_c/Nexon/Library", isDirectory: true)
        try files.createDirectory(at: library.appendingPathComponent("Another game"), withIntermediateDirectories: true)
        precondition(!processes.canRelaunchAfterLegacyQuit(expired))
    } catch {
        preconditionFailure("Legacy launcher scope fixture could not be prepared: \(error.localizedDescription)")
    }
}

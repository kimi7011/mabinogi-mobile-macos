import Darwin
import Foundation

func testZhuyinRuntime() {
    let fm = FileManager.default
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

func testGameExitTracker() {
    testGameExitSnapshotCache()
    testLegacyNexonInvocation()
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
    func startup(_ argv: [String]) -> NexonStartupMember? {
        buffer(for: argv, environment: ["WINEPREFIX=/fixture/Bottle", "--nxl=" + Launcher.gameURL]).withUnsafeBytes {
            guard let args = WineProcessArguments($0), args.winePrefix == "/fixture/Bottle" else { return nil }
            return NexonStartupMember.classify(args, bottle: bottle)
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
        precondition(!processes.isDedicatedGameBottle())
        precondition(processes.canRelaunchAfterLegacyQuit(expired))
        let library = alias.appendingPathComponent("drive_c/Nexon/Library", isDirectory: true)
        try files.createDirectory(at: library.appendingPathComponent("Another game"), withIntermediateDirectories: true)
        precondition(!processes.canRelaunchAfterLegacyQuit(expired))
    } catch {
        preconditionFailure("Legacy launcher scope fixture could not be prepared: \(error.localizedDescription)")
    }
}

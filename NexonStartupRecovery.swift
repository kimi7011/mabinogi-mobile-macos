import Foundation
import Darwin

enum NexonStartupMember {
    case elsewhere, server, play, service, busy

    static func classify(_ args: WineProcessArguments, bottle: NexonBottle, allowShutdown: Bool) -> Self {
        if args.matches([bottle.windowsClient] + Launcher.flags + ["--nxl=" + Launcher.gameURL, bottle.windowsFrontEnd, ""]) {
            return .play
        }
        let system = #"C:\windows\system32\"#
        if ["services.exe", "winedevice.exe", "plugplay.exe", "svchost.exe", "rpcss.exe"].contains(where: { args.runs(system + $0) }) ||
            args.matches([system + "explorer.exe", "/desktop", ""]) ||
            args.runs(#"C:\Nexon\Library\MabinogiMobile_TW\appdata\BlackCipher\BlackCipher64.aes"#) {
            return .service
        }
        if allowShutdown, ["wineboot.exe", system + "wineboot.exe"].contains(where: {
            args.matches([$0, "--end-session", "--shutdown", ""])
        }) { return .service }
        // This includes the runtime, updater, CEF helpers, login callbacks and other Windows apps.
        return .busy
    }
}

struct NexonStartupSnapshot: Equatable {
    var server: WatchedProcess?
    var clients: [WatchedProcess: UInt64] = [:]

    func canFinishShutdown(of original: Self) -> Bool {
        server != nil && server == original.server && clients.keys.allSatisfy { original.clients[$0] != nil }
    }
}

final class NexonStartupRecovery {
    enum Result { case leaveRunning, retry, failed }
    private let bottle: NexonBottle
    private let wine: URL
    private let processes: GameExitProcesses
    private let mayRestart: Bool
    private let completion: (Result) -> Void
    private var work: DispatchWorkItem?
    private var lock: Int32 = -1
    private var cancelled = false

    init(bottle: NexonBottle, wine: URL, processes: GameExitProcesses, mayRestart: Bool,
         completion: @escaping (Result) -> Void) {
        self.bottle = bottle
        self.wine = wine
        self.processes = processes
        self.mayRestart = mayRestart
        self.completion = completion
    }

    func start() {
        // Normal game starts cancel this check as soon as the game appears.
        after(12) { $0.observe(previous: nil, deadline: .now() + 120) }
    }

    func cancel() {
        cancelled = true
        work?.cancel()
        work = nil
        if lock >= 0 { close(lock); lock = -1 }
    }

    private func after(_ seconds: Double, _ action: @escaping (NexonStartupRecovery) -> Void) {
        let item = DispatchWorkItem { [weak self] in
            guard let self, !self.cancelled else { return }
            action(self)
        }
        work = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    private func finish(_ result: Result) {
        guard !cancelled else { return }
        defer { cancel() }
        completion(result)
    }

    private func observe(previous: NexonStartupSnapshot?, deadline: DispatchTime) {
        guard let sample = processes.startupSnapshot(), DispatchTime.now() < deadline else {
            return finish(.leaveRunning)
        }
        guard sample.server != nil, !sample.clients.isEmpty else {
            // A cold launch may still be creating the first Wine process.
            return after(10) { $0.observe(previous: nil, deadline: deadline) }
        }
        guard previous == sample else {
            return after(30) { $0.observe(previous: sample, deadline: deadline) }
        }
        guard mayRestart else { return finish(.failed) }
        // Separate launcher instances must not both restart the same bottle.
        lock = open(bottle.directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0,
              processes.startupSnapshot() == sample else { return finish(.leaveRunning) }
        NSLog("Nexon 在背景等待啟動，正在重新開啟選定的瑪奇容器")
        guard run(wine, ["--bottle", bottle.name, "--scope", "private", "--no-update", "--no-gui",
                         "--no-wait", "--debugmsg", "-all", "wineboot.exe", "--end-session", "--shutdown"]) else {
            return finish(.failed)
        }
        waitForShutdown(sample, deadline: .now() + 12, forced: false)
    }

    private func waitForShutdown(_ original: NexonStartupSnapshot, deadline: DispatchTime, forced: Bool) {
        guard let server = original.server else { return finish(.leaveRunning) }
        if processes.hasExited(server) && original.clients.keys.allSatisfy(processes.hasExited) {
            guard let current = processes.startupSnapshot(), current.server == nil, current.clients.isEmpty else {
                return finish(.leaveRunning)
            }
            return finish(.retry)
        }
        if DispatchTime.now() < deadline {
            return after(0.5) { $0.waitForShutdown(original, deadline: deadline, forced: forced) }
        }
        guard !forced else { return finish(.failed) }
        guard let current = processes.startupSnapshot(allowShutdown: true),
              current.canFinishShutdown(of: original), processes.isCurrent(server) else { return finish(.leaveRunning) }
        let wineserver = wine.deletingLastPathComponent().appendingPathComponent("wineserver")
        guard run(wineserver, ["-k"]) else { return finish(.failed) }
        NSLog("Nexon 容器未回應正常結束，已要求 CrossOver 結束該容器")
        after(0.5) { $0.waitForShutdown(original, deadline: .now() + 12, forced: true) }
    }

    private func run(_ executable: URL, _ arguments: [String]) -> Bool {
        let task = Process()
        task.executableURL = executable
        task.arguments = arguments
        var env = Launcher.environment(bottle: bottle, inherited: ProcessInfo.processInfo.environment)
        env["WINEPREFIX"] = bottle.directory.path
        env["CX_BOTTLE"] = bottle.name
        task.environment = env
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        do { try task.run(); return true } catch { return false }
    }
}

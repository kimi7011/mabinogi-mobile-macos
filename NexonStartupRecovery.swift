import Foundation
import Darwin

struct PreviousWineSession: Equatable {
    let server: WatchedProcess
    let login: UInt64
    let inode: ino_t

    func predatesLogin(_ process: WatchedProcess) -> Bool {
        process.startSeconds > 0 && process.startSeconds < login
    }

    // Only an ordinary play request with a pre-login server gets diagnostics.
    // An anonymous file avoids blocking on stderr inherited by Wine children.
    func diagnosticFile() -> FileHandle? {
        guard let file = tmpfile() else { return nil }
        defer { fclose(file) }
        let fd = fcntl(fileno(file), F_DUPFD_CLOEXEC, 0)
        return fd < 0 ? nil : FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    func missingSyncService(status: Int32, reason: Process.TerminationReason, diagnostics file: FileHandle) -> Bool {
        guard reason == .exit, status == 1 else { return false }
        var bytes = [UInt8](repeating: 0, count: 8192)
        let count = pread(file.fileDescriptor, &bytes, bytes.count, 0)
        guard count > 0 else { return false }
        let message = "err:sync:msync_init Failed bootstrap_look_up for wine-\(String(inode, radix: 16))-msync"
        return String(decoding: bytes.prefix(count), as: UTF8.self).split(whereSeparator: \.isNewline).contains { line in
            let fields = line.split(separator: ":", maxSplits: 1)
            return fields.count == 2 && fields[0].allSatisfy(\.isHexDigit) && fields[1] == message
        }
    }
}

enum NexonStartupMember {
    case elsewhere, server, play, service, busy

    static func classify(_ args: WineProcessArguments, bottle: NexonBottle, disconnected: Bool = false) -> Self {
        if args.matches([bottle.windowsClient] + Launcher.flags + ["--nxl=" + Launcher.gameURL, bottle.windowsFrontEnd, ""]) {
            return .play
        }
        if args.hasNexonLink { return .busy }
        let system = #"C:\windows\system32\"#
        if ["services.exe", "winedevice.exe", "plugplay.exe", "svchost.exe", "rpcss.exe"].contains(where: { args.runs(system + $0) }) ||
            args.matches([system + "explorer.exe", "/desktop", ""]) ||
            args.runs(#"C:\Nexon\Library\MabinogiMobile_TW\appdata\BlackCipher\BlackCipher64.aes"#) {
            return .service
        }
        // These are normally signs of an active Nexon session. Only allow
        // them after Wine reported a lost service from a previous login.
        if disconnected {
            let helper = args.runs(bottle.windowsClient) &&
                (args.argument(1, equals: "--type=renderer") || args.argument(1, equals: "--type=utility"))
            let console = args.runs(system + "conhost.exe") &&
                args.argument(1, equals: "--server") && args.argument(3, equals: "--headless")
            if helper || console || args.runs(bottle.windowsRuntime) { return .service }
        }
        // This includes the runtime, updater, CEF helpers, login callbacks and other Windows apps.
        return .busy
    }
}

struct NexonStartupSnapshot: Equatable {
    var server: WatchedProcess?
    var clients: [WatchedProcess: UInt64] = [:]
    var disconnectedClients: Set<WatchedProcess> = []
}

final class NexonStartupRecovery {
    enum Result { case leaveRunning, retry, failed, disconnected }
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

    func recoverDisconnectedSession(_ session: PreviousWineSession) {
        guard !cancelled else { return }
        work?.cancel()
        guard mayRestart, lock < 0, let sample = processes.startupSnapshot(disconnected: session),
              lockBottle(), processes.endDisconnectedSession(session, matching: sample) else {
            return finish(.disconnected)
        }
        NSLog("上次登入的 Wine 同步服務已失效，正在等待舊容器程序結束")
        waitForShutdown(sample, deadline: .now() + 12, failure: .disconnected)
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
        guard lockBottle(), processes.startupSnapshot() == sample else { return finish(.leaveRunning) }
        NSLog("Nexon 在背景等待啟動，正在重新開啟選定的瑪奇容器")
        guard requestShutdown() else {
            return finish(.failed)
        }
        waitForShutdown(sample, deadline: .now() + 12)
    }

    private func lockBottle() -> Bool {
        lock = open(bottle.directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        return lock >= 0 && flock(lock, LOCK_EX | LOCK_NB) == 0
    }

    private func waitForShutdown(_ original: NexonStartupSnapshot, deadline: DispatchTime, failure: Result = .failed) {
        guard let server = original.server else { return finish(.leaveRunning) }
        if processes.hasExited(server) && original.clients.keys.allSatisfy(processes.hasExited) &&
            original.disconnectedClients.allSatisfy(processes.hasExited) {
            guard let current = processes.startupSnapshot(), current.server == nil, current.clients.isEmpty else {
                return finish(failure == .disconnected ? .disconnected : .leaveRunning)
            }
            return finish(.retry)
        }
        guard DispatchTime.now() < deadline else { return finish(failure) }
        after(0.5) { $0.waitForShutdown(original, deadline: deadline, failure: failure) }
    }

    private func requestShutdown() -> Bool {
        let task = Process()
        task.executableURL = wine
        task.arguments = ["--bottle", bottle.name, "--scope", "private", "--no-update", "--no-gui",
                          "--no-wait", "--debugmsg", "-all", "wineboot.exe", "--end-session", "--shutdown"]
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

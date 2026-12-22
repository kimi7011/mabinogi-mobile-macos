import AppKit
import Darwin

struct WatchedProcess: Hashable {
    let pid: pid_t
    let startSeconds: UInt64
    let startMicroseconds: UInt64
}

struct GameExitSnapshot {
    let games: Set<WatchedProcess>
    let launchers: Set<WatchedProcess>

    var soleIdleLauncher: WatchedProcess? {
        games.isEmpty && launchers.count == 1 ? launchers.first : nil
    }
}

// KERN_PROCARGS2 holds the native executable, argv and the environment. Compare
// command arguments in place; login callbacks can contain credentials.
struct WineProcessArguments {
    private let bytes: UnsafeRawBufferPointer
    private let arguments: [Range<Int>]
    private let environmentStart: Int

    init?(_ bytes: UnsafeRawBufferPointer) {
        let word = MemoryLayout<Int32>.size
        guard bytes.count > word, bytes[word] == UInt8(ascii: "/") else { return nil }
        var count: Int32 = 0
        withUnsafeMutableBytes(of: &count) { $0.copyBytes(from: bytes.prefix(word)) }
        guard (1...4096).contains(count) else { return nil }
        var cursor = word
        while cursor < bytes.count && bytes[cursor] != 0 { cursor += 1 }
        while cursor < bytes.count && bytes[cursor] == 0 { cursor += 1 }
        var args: [Range<Int>] = []
        for _ in 0..<count {
            let start = cursor
            while cursor < bytes.count && bytes[cursor] != 0 { cursor += 1 }
            guard cursor < bytes.count else { return nil }
            args.append(start..<cursor)
            cursor += 1
        }
        self.bytes = bytes
        arguments = args
        environmentStart = cursor
    }

    func matches(_ expected: [String]) -> Bool {
        arguments.count == expected.count && zip(arguments, expected).allSatisfy { bytes[$0].elementsEqual($1.utf8) }
    }

    func argument(_ index: Int, equals value: String) -> Bool {
        arguments.indices.contains(index) && bytes[arguments[index]].elementsEqual(value.utf8)
    }

    func runs(_ executable: String) -> Bool {
        argument(0, equals: executable)
    }

    var hasNexonLink: Bool {
        arguments.contains { bytes[$0].starts(with: "--nxl=".utf8) || bytes[$0].starts(with: "nxl:".utf8) }
    }

    var runsTaiwanGame: Bool {
        runs(#"C:\Nexon\Library\MabinogiMobile_TW\appdata\MabinogiMobile.exe"#) || runs("MabinogiMobile.exe")
    }

    var winePrefix: String? {
        let key = "WINEPREFIX=".utf8
        var cursor = environmentStart
        while cursor < bytes.count {
            let start = cursor
            while cursor < bytes.count && bytes[cursor] != 0 { cursor += 1 }
            let entry = bytes[start..<cursor]
            if entry.starts(with: key) {
                return String(bytes: entry.dropFirst(key.count), encoding: .utf8)
            }
            cursor += 1
        }
        return nil
    }
}

enum NexonClientInvocation {
    static func isLegacy(_ bytes: UnsafeRawBufferPointer, bottle: NexonBottle) -> Bool {
        // Two bottles may share a launcher directory. Only offer to quit
        // the one that actually belongs to the selected Wine prefix.
        guard let args = WineProcessArguments(bytes),
              args.matches([bottle.windowsClient, bottle.windowsFrontEnd, ""]),
              let prefix = args.winePrefix, prefix.hasPrefix("/") else { return false }
        return GameExitProcesses.canonical(URL(fileURLWithPath: prefix)).path ==
               GameExitProcesses.canonical(bottle.directory).path
    }
}

struct GameExitProcesses {
    private enum Executable {
        case missing, unknown, available(URL)
    }

    private enum ProcessStatus {
        case gone, unknown, running(uid_t, WatchedProcess)
    }

    private struct FileIdentity: Hashable {
        let device: dev_t
        let inode: ino_t
    }

    private let bottle: NexonBottle
    private let bottleDirectory: URL
    private let wineRoots: [URL]
    private let wineEntry: URL
    private let alternateLoader: URL?
    private let wineLoaderFiles: Set<FileIdentity>
    private let serverFiles: Set<FileIdentity>
    private let userTemporaryDirectory: URL?
    private static let wineNames = ["wine", "wine64", "wine-preloader", "wine64-preloader", "wineloader"]

    init(bottle: NexonBottle, wine: URL, alternateWine: URL? = nil) {
        self.bottle = bottle
        bottleDirectory = Self.canonical(bottle.directory)
        let crossOver = wine.deletingLastPathComponent().deletingLastPathComponent()
        wineRoots = ["lib/wine", "lib64/wine"].map { Self.canonical(crossOver.appendingPathComponent($0)) }
        wineEntry = Self.canonical(wine)
        let loader = "lib/wine/x86_64-unix/wine"
        alternateLoader = alternateWine.flatMap { entry in
            let other = Self.canonical(entry.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(loader))
            guard other != Self.canonical(crossOver.appendingPathComponent(loader)),
                  Self.regularFileIdentity(other) != nil,
                  FileManager.default.contentsEqual(atPath: other.path, andPath: crossOver.appendingPathComponent(loader).path)
            else { return nil }
            return other
        }
        let loaderDirectories = wineRoots.flatMap { root in
            let children = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
            return [root] + children.filter { $0.lastPathComponent.hasSuffix("-unix") && Self.isWithin(Self.canonical($0), root) }
        }
        let loaderPaths = loaderDirectories.flatMap { directory in
            Self.wineNames.map { directory.appendingPathComponent($0) }
        }
        wineLoaderFiles = Set(([wineEntry] + loaderPaths + [alternateLoader].compactMap { $0 }).compactMap(Self.regularFileIdentity))
        let serverEntries = [wine, alternateLoader == nil ? nil : alternateWine].compactMap { $0 }
        serverFiles = Set(serverEntries.compactMap { Self.regularFileIdentity($0.deletingLastPathComponent().appendingPathComponent("wineserver")) })
        userTemporaryDirectory = Self.systemTemporaryDirectory()
    }

    // A scheduling hint only. A match still needs a bottle-specific scan.
    static func hasApplicationCandidate(_ executable: URL) -> Bool {
        let name = executable.lastPathComponent.lowercased()
        return NSWorkspace.shared.runningApplications.contains {
            $0.activationPolicy == .regular && $0.executableURL?.lastPathComponent.lowercased() == name
        }
    }

    func hasGameCandidate() -> Bool {
        Self.hasApplicationCandidate(bottle.taiwanGameExecutable)
    }

    func snapshot() -> GameExitSnapshot? {
        // We need Nexon only while waiting for login or checking an idle legacy client.
        // A live game already rules out a restart.
        switch executable(at: bottle.taiwanGameExecutable) {
        case let .available(game):
            guard let games = processes(mapping: game, requireLauncherApplication: false) else { return nil }
            if !games.isEmpty { return GameExitSnapshot(games: games, launchers: []) }
        case .missing: break
        case .unknown:
            return nil
        }
        guard case let .available(launcher) = executable(at: bottle.executable),
              let launchers = processes(mapping: launcher, requireLauncherApplication: true) else { return nil }
        return GameExitSnapshot(games: [], launchers: launchers)
    }

    func hasExited(_ identity: WatchedProcess) -> Bool {
        switch Self.status(of: identity.pid) {
        case .gone: return true
        case .unknown: return false
        case let .running(_, now): return now != identity
        }
    }

    func isDedicatedGameBottle() -> Bool {
        guard case let .available(game) = executable(at: bottle.taiwanGameExecutable) else { return false }
        return hasDedicatedLibrary(game.deletingLastPathComponent().deletingLastPathComponent(), allowMissing: false)
    }

    private func hasDedicatedLibrary(_ gameDirectory: URL, allowMissing: Bool) -> Bool {
        let library = Self.canonical(bottle.directory.appendingPathComponent("drive_c/Nexon/Library", isDirectory: true))
        guard Self.isWithin(library, bottleDirectory), gameDirectory.deletingLastPathComponent().path == library.path else { return false }
        let entries: [URL]
        do {
            entries = try FileManager.default.contentsOfDirectory(at: library,
                includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey])
        } catch let error as CocoaError {
            return allowMissing && (error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile)
        } catch { return false }
        let gameDirectoryName = gameDirectory.lastPathComponent
        guard allowMissing || entries.contains(where: { $0.lastPathComponent == gameDirectoryName }) else { return false }
        // Nexon can manage other games in the same bottle. Any other library directory or link is ambiguous.
        return entries.allSatisfy { entry in
            guard let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]),
                  values.isSymbolicLink == false else { return false }
            return entry.lastPathComponent == gameDirectoryName ? values.isDirectory == true : values.isRegularFile == true
        }
    }

    func legacyLauncher() -> WatchedProcess? {
        guard allowsLegacyRestart(), let identity = snapshot()?.soleIdleLauncher,
              isLegacyInvocation(of: identity) else { return nil }
        return identity
    }

    func requestLegacyQuit(_ identity: WatchedProcess) -> Bool {
        guard legacyLauncher() == identity, let application = launcherApplication(pid: identity.pid),
              isCurrent(identity) else { return false }
        return application.terminate()
    }

    func canRelaunchAfterLegacyQuit(_ identity: WatchedProcess) -> Bool {
        guard hasExited(identity), allowsLegacyRestart(), let current = snapshot() else { return false }
        return current.games.isEmpty && current.launchers.isEmpty
    }

    private func allowsLegacyRestart() -> Bool {
        switch executable(at: bottle.taiwanGameExecutable) {
        case let .available(game):
            return hasDedicatedLibrary(game.deletingLastPathComponent().deletingLastPathComponent(), allowMissing: false)
        case .missing:
            let directory = Self.canonical(bottle.taiwanGameExecutable.deletingLastPathComponent().deletingLastPathComponent())
            return hasDedicatedLibrary(directory, allowMissing: true)
        case .unknown:
            return false
        }
    }

    func isCurrent(_ identity: WatchedProcess) -> Bool {
        guard case let .running(uid, live) = Self.status(of: identity.pid) else { return false }
        return uid == getuid() && live == identity
    }

    private func isLegacyInvocation(of identity: WatchedProcess) -> Bool {
        withArguments(of: identity) { NexonClientInvocation.isLegacy($0, bottle: bottle) } ?? false
    }

    private func withArguments<T>(of identity: WatchedProcess, _ read: (UnsafeRawBufferPointer) -> T?) -> T? {
        guard isCurrent(identity) else { return nil }
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, identity.pid]
        var count = 0
        guard sysctl(&mib, 3, nil, &count, nil, 0) == 0, (1...1_048_576).contains(count) else { return nil }
        var bytes = [UInt8](repeating: 0, count: count)
        return bytes.withUnsafeMutableBytes { buffer in
            guard let pointer = buffer.baseAddress else { return nil }
            defer { _ = memset_s(pointer, buffer.count, 0, buffer.count) }
            guard sysctl(&mib, 3, pointer, &count, nil, 0) == 0, (1...buffer.count).contains(count),
                  isCurrent(identity) else { return nil }
            return read(UnsafeRawBufferPointer(start: pointer, count: count))
        }
    }

    private func executable(at file: URL) -> Executable {
        let resolved = Self.canonical(file)
        guard Self.isWithin(resolved, bottleDirectory), resolved.lastPathComponent == file.lastPathComponent else { return .unknown }
        var info = stat()
        if resolved.path.withCString({ fstatat(AT_FDCWD, $0, &info, 0) }) != 0 {
            return errno == ENOENT || errno == ENOTDIR ? .missing : .unknown
        }
        return (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) && info.st_size > 0 ? .available(resolved) : .unknown
    }

    private func processes(mapping executable: URL, requireLauncherApplication: Bool) -> Set<WatchedProcess>? {
        guard let pids = Self.pids(mapping: executable) else { return nil }
        var found = Set<WatchedProcess>()
        for pid in pids {
            switch Self.status(of: pid) {
            case .gone: continue
            case .unknown: return nil
            case let .running(uid, identity):
                guard uid == getuid() else { continue }
                guard let host = Self.hostExecutable(of: pid) else {
                    if hasExited(identity) { continue }
                    return nil
                }
                guard isWineHost(host) else { continue }
                guard let workingDirectory = Self.workingDirectory(of: pid) else {
                    if hasExited(identity) { continue }
                    return nil
                }
                guard Self.isWithin(workingDirectory, bottleDirectory) else { continue }
                if requireLauncherApplication {
                    guard launcherApplication(pid: pid) != nil else { continue }
                } else {
                    // Nexon's updater opens this file too. proc_pidpath may return
                    // any hard link to the shared Wine loader, even for a game.
                    guard let isGame = withArguments(of: identity, { WineProcessArguments($0)?.runsTaiwanGame }) else {
                        if hasExited(identity) { continue }
                        return nil
                    }
                    guard isGame else { continue }
                }
                found.insert(identity)
            }
        }
        return found
    }

    private func isWineHost(_ host: URL) -> Bool {
        if host.path == wineEntry.path || host.path == alternateLoader?.path ||
            (Self.wineNames.contains(host.lastPathComponent) && wineRoots.contains(where: { Self.isWithin(host, $0) })) {
            return true
        }
        // CrossOver can give a hard link to its Wine loader the Windows application's name.
        let parent = host.deletingLastPathComponent()
        guard let userTemporaryDirectory, parent.lastPathComponent.hasPrefix("winetemp-"),
              parent.deletingLastPathComponent().path == userTemporaryDirectory.path,
              let identity = Self.regularFileIdentity(host) else { return false }
        return wineLoaderFiles.contains(identity)
    }

    private static func regularFileIdentity(_ file: URL) -> FileIdentity? {
        var info = stat()
        guard file.path.withCString({ fstatat(AT_FDCWD, $0, &info, 0) }) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else { return nil }
        return FileIdentity(device: info.st_dev, inode: info.st_ino)
    }

    private static func systemTemporaryDirectory() -> URL? {
        let size = confstr(_CS_DARWIN_USER_TEMP_DIR, nil, 0)
        guard size > 1, size <= Int(PATH_MAX) else { return nil }
        var path = [CChar](repeating: 0, count: size)
        guard confstr(_CS_DARWIN_USER_TEMP_DIR, &path, size) == size else { return nil }
        return canonical(URL(fileURLWithPath: String(cString: path), isDirectory: true))
    }

    private func launcherApplication(pid: pid_t) -> NSRunningApplication? {
        guard let application = NSRunningApplication(processIdentifier: pid), !application.isTerminated,
              application.activationPolicy == .regular,
              application.executableURL?.lastPathComponent.lowercased() == bottle.executable.lastPathComponent.lowercased() else { return nil }
        return application
    }

    fileprivate static func canonical(_ url: URL) -> URL {
        let absolute = url.standardizedFileURL
        if let path = absolute.path.withCString({ realpath($0, nil) }) {
            defer { free(path) }
            return URL(fileURLWithPath: String(cString: path))
        }
        let error = errno
        let parent = absolute.deletingLastPathComponent()
        guard error == ENOENT, parent.path != absolute.path, !parent.path.isEmpty else {
            return absolute
        }
        // First-time launch can precede creation of Nexon/Library. Resolve its existing ancestors too.
        return canonical(parent).appendingPathComponent(absolute.lastPathComponent)
    }

    private static func isWithin(_ url: URL, _ directory: URL) -> Bool {
        url.pathComponents.starts(with: directory.pathComponents)
    }

    private static func pids(mapping file: URL) -> [pid_t]? {
        file.path.withCString { path in
            let type = UInt32(PROC_UID_ONLY), flags = UInt32(PROC_LISTPIDSPATH_EXCLUDE_EVTONLY)
            let stride = MemoryLayout<pid_t>.stride
            let estimatedBytes = proc_listpidspath(type, getuid(), path, flags, nil, 0)
            guard estimatedBytes >= 0 else { return nil }
            var capacity = Int(estimatedBytes) / stride + 32
            for _ in 0..<2 {
                var pids = [pid_t](repeating: 0, count: capacity)
                let countBytes = pids.withUnsafeMutableBytes { buffer in
                    proc_listpidspath(type, getuid(), path, flags, buffer.baseAddress, Int32(buffer.count))
                }
                guard countBytes >= 0, Int(countBytes).isMultiple(of: stride) else { return nil }
                let count = Int(countBytes) / stride
                if count < capacity { return pids.prefix(count).filter { $0 > 0 } }
                capacity *= 2
            }
            return nil
        }
    }

    private static func status(of pid: pid_t) -> ProcessStatus {
        guard pid > 0 else { return .unknown }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        errno = 0
        let bytes = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size)
        guard bytes == size, info.pbi_pid == UInt32(pid) else { return errno == ESRCH ? .gone : .unknown }
        if info.pbi_status == UInt32(SZOMB) { return .gone }
        return .running(info.pbi_uid, WatchedProcess(pid: pid, startSeconds: info.pbi_start_tvsec,
                                                   startMicroseconds: info.pbi_start_tvusec))
    }

    private static func hostExecutable(of pid: pid_t) -> URL? {
        // libproc uses four PATH_MAX units for its executable path buffer.
        var path = [CChar](repeating: 0, count: 4 * Int(PATH_MAX))
        guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return nil }
        return canonical(URL(fileURLWithPath: String(cString: path)))
    }

    private static func workingDirectory(of pid: pid_t) -> URL? {
        var vnode = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &vnode, size) == size else { return nil }
        let path = withUnsafeBytes(of: &vnode.pvi_cdir.vip_path) { bytes in
            String(decoding: bytes.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        guard path.hasPrefix("/") else { return nil }
        return canonical(URL(fileURLWithPath: path, isDirectory: true))
    }
}

extension GameExitProcesses {
    private static func consoleLogin() -> UInt64? {
        setutxent()
        defer { endutxent() }
        while let entry = getutxent()?.pointee {
            guard entry.ut_type == USER_PROCESS, entry.ut_tv.tv_sec > 0,
                  withUnsafeBytes(of: entry.ut_line, { $0.prefix { $0 != 0 }.elementsEqual("console".utf8) }),
                  withUnsafeBytes(of: entry.ut_user, { $0.prefix { $0 != 0 }.elementsEqual(NSUserName().utf8) })
            else { continue }
            return UInt64(entry.ut_tv.tv_sec)
        }
        return nil
    }

    // Ask the kernel who holds Wine's prefix lock. An old file alone says
    // nothing about whether a server is still alive. Never remove it.
    static func previousSession(in bottle: NexonBottle) -> PreviousWineSession? {
        var info = stat()
        guard stat(bottle.directory.path, &info) == 0, info.st_ino != 0 else { return nil }
        let key = "\(String(info.st_dev, radix: 16))-\(String(info.st_ino, radix: 16))"
        let fd = open("/tmp/.wine-\(getuid())/server-\(key)/lock", O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var owner = flock()
        owner.l_type = Int16(F_WRLCK)
        owner.l_whence = Int16(SEEK_SET)
        guard fcntl(fd, F_GETLK, &owner) == 0, owner.l_type == F_WRLCK, owner.l_pid > 1,
              case let .running(uid, server) = status(of: owner.l_pid), uid == getuid(),
              let login = consoleLogin(), server.startSeconds > 0, server.startSeconds < login else { return nil }
        return PreviousWineSession(server: server, login: login, inode: info.st_ino)
    }

    // A Wine process can be blocked before mapping its Windows EXE or registering
    // with Launch Services. Identify it by the native loader and its Wine prefix.
    func startupSnapshot(disconnected session: PreviousWineSession? = nil) -> NexonStartupSnapshot? {
        if let session {
            guard isCurrent(session.server), let server = Self.hostExecutable(of: session.server.pid),
                  let file = Self.regularFileIdentity(server) else { return nil }
            if !serverFiles.contains(file) {
                // An upgrade can leave the previous private Wine tree in use.
                // Scope its loader identities to this disconnected scan only.
                guard Self.previousSession(in: bottle) == session,
                      let previous = ZhuyinRuntime.previousWine(forServer: server, matching: wineEntry) else { return nil }
                return GameExitProcesses(bottle: bottle, wine: wineEntry, alternateWine: previous)
                    .scanStartupSnapshot(disconnected: session)
            }
        }
        return scanStartupSnapshot(disconnected: session)
    }

    private func scanStartupSnapshot(disconnected session: PreviousWineSession?) -> NexonStartupSnapshot? {
        guard isDedicatedGameBottle(), let pids = Self.userPIDs() else { return nil }
        if session != nil {
            guard let current = snapshot(), current.games.isEmpty, current.launchers.isEmpty else { return nil }
        }
        var result = NexonStartupSnapshot()
        for pid in pids {
            guard let host = Self.hostExecutable(of: pid) else { continue }
            let isServer = host.lastPathComponent == "wineserver"
            guard isServer || isWineHost(host) || host.pathExtension.lowercased() == "exe" ||
                    host.deletingLastPathComponent().lastPathComponent.hasPrefix("winetemp-") ||
                    Self.wineNames.contains(host.lastPathComponent) else { continue }
            guard case let .running(uid, identity) = Self.status(of: pid), uid == getuid() else { continue }
            let member: NexonStartupMember? = withArguments(of: identity) { bytes in
                guard let args = WineProcessArguments(bytes), let prefix = args.winePrefix,
                      prefix.hasPrefix("/") else { return nil }
                guard Self.canonical(URL(fileURLWithPath: prefix)).path == bottleDirectory.path else { return .elsewhere }
                if isServer {
                    guard let file = Self.regularFileIdentity(host), serverFiles.contains(file) else { return .busy }
                    return .server
                }
                guard isWineHost(host) else { return .busy }
                return NexonStartupMember.classify(args, bottle: bottle, disconnected: session != nil)
            }
            if hasExited(identity) { continue }
            if let session, member != .elsewhere {
                guard session.predatesLogin(identity) else { return nil }
            }
            switch member {
            case .elsewhere: continue
            case .service: break
            case .server:
                guard result.server == nil else { return nil }
                result.server = identity
                continue
            case .play:
                guard Self.workingDirectory(of: pid)?.path == Self.canonical(bottle.clientDirectory).path,
                      isCurrent(identity) else { return nil }
                if session == nil {
                    guard let cpu = Self.cpuTime(of: pid) else { return nil }
                    result.clients[identity] = cpu
                }
            case .busy, nil: return nil
            }
            // Disconnected processes can still consume CPU, even with no
            // desktop. Track all of them by identity until they exit.
            if session != nil { result.disconnectedClients.insert(identity) }
        }
        if let session, result.server != session.server { return nil }
        guard result.clients.isEmpty || result.server != nil else { return nil }
        if !result.clients.isEmpty || !result.disconnectedClients.isEmpty {
            let owners = Set(result.clients.keys.map(\.pid)).union(result.disconnectedClients.map(\.pid))
            // Include minimized, hidden and other-Space windows. Only metadata is read.
            guard let windows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
                    as? [[String: Any]], !windows.contains(where: {
                        ($0[kCGWindowLayer as String] as? Int) == 0 &&
                        owners.contains($0[kCGWindowOwnerPID as String] as? pid_t ?? -1)
                    }) else { return nil }
        }
        return result
    }

    func endDisconnectedSession(_ session: PreviousWineSession, matching sample: NexonStartupSnapshot) -> Bool {
        // wineboot also needs the missing MSync service. Address just the
        // revalidated server, never a replacement picked by bottle name.
        guard startupSnapshot(disconnected: session) == sample,
              Self.previousSession(in: bottle) == session, isCurrent(session.server) else { return false }
        // SIGINT lets wineserver shut down its Windows processes. SIGTERM
        // can leave the clients blocked even after the server has exited.
        return kill(session.server.pid, SIGINT) == 0
    }

    private static func userPIDs() -> [pid_t]? {
        let type = UInt32(PROC_UID_ONLY), stride = MemoryLayout<pid_t>.stride
        let estimate = proc_listpids(type, getuid(), nil, 0)
        guard estimate > 0 else { return nil }
        var pids = [pid_t](repeating: 0, count: Int(estimate) / stride + 64)
        let count = pids.withUnsafeMutableBytes { proc_listpids(type, getuid(), $0.baseAddress, Int32($0.count)) }
        guard count > 0, Int(count) < pids.count * stride, Int(count).isMultiple(of: stride) else { return nil }
        return pids.prefix(Int(count) / stride).filter { $0 > 0 }
    }

    private static func cpuTime(of pid: pid_t) -> UInt64? {
        var task = proc_taskinfo()
        let size = Int32(MemoryLayout.size(ofValue: task))
        guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, size) == size else { return nil }
        return task.pti_total_user + task.pti_total_system
    }
}

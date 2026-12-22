import CryptoKit
import Darwin
import Foundation

/// Prepare the Taiwan launch's private Wine copy. CrossOver.app is read-only input.
enum ZhuyinRuntime {
    static let build = "26.3.0.39832"
    enum Module: CaseIterable {
        case input, dock, video

        var path: String {
            switch self {
            case .input: return "lib/wine/x86_64-windows/imm32.dll"
            case .dock: return "lib/wine/x86_64-unix/winemac.so"
            case .video: return "lib/wine/x86_64-unix/winegstreamer.so"
            }
        }
        var originalHash: String {
            switch self {
            case .input: return "c5b2908365fb11f110fc57e284c7cef2e1ce77728be804b3b265516d80d719ef"
            case .dock: return "a46e1c63a5096210626d64ef6c62ddea7632f95dbcf437b1a3bf006d43dcf532"
            case .video: return "1a1b12a5860447a3e9aa73d29c6a0686a0526c193cc863fd7cfab0a9eaa1c0d3"
            }
        }
        var payload: URL? {
            switch self {
            case .input: return Bundle.main.url(forResource: "WineIME", withExtension: "dll")
            case .dock: return Bundle.main.url(forResource: "WineDock", withExtension: "so")
            case .video: return Bundle.main.url(forResource: "WineGStreamer", withExtension: "so")
            }
        }
        var patchedHash: String {
            AppRelease.expectedDigest(in: manifest, for: (path as NSString).lastPathComponent) ?? ""
        }
    }

    private static let manifest: String = {
        guard let file = Bundle.main.url(forResource: "WineIME-SHA256", withExtension: "txt") else { return "" }
        return (try? String(contentsOf: file, encoding: .utf8)) ?? ""
    }()
    private static let loader = "lib/wine/x86_64-unix/wine"
    private static let kernel = "lib/wine/x86_64-windows/kernelbase.dll"
    private static let files = FileManager.default

    static var cache: URL {
        files.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("io.github.kimi7011.mabinogi-mobile-macos/wine-ime", isDirectory: true)
    }

    private static func regular(_ file: URL) -> Bool {
        var info = stat()
        return lstat(file.path, &info) == 0 && info.st_mode & S_IFMT == S_IFREG
    }

    private static func containedFile(_ file: URL, in root: URL) -> Bool {
        regular(file) && file.resolvingSymlinksInPath().pathComponents.starts(with: root.resolvingSymlinksInPath().pathComponents)
    }

    private static func failure(_ message: String) -> NSError {
        NSError(domain: "Mabinogi.WineIME", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    struct Installation {
        let source: URL
        let target: URL
        let modules: [Module]
        let kernelHash: String
        var wine: URL { target.appendingPathComponent("bin/wine") }

        func ready() -> Bool { ready(at: target) }

        fileprivate func ready(at root: URL) -> Bool {
            let wine = root.appendingPathComponent("bin/wine")
            let builtin = root.appendingPathComponent(kernel)
            var dir = stat()
            return lstat(root.path, &dir) == 0 && dir.st_mode & S_IFMT == S_IFDIR &&
                containedFile(builtin, in: root) && (try? AppRelease.sha256(of: builtin)) == kernelHash &&
                modules.allSatisfy { module in
                    let file = root.appendingPathComponent(module.path)
                    return containedFile(file, in: root) && (try? AppRelease.sha256(of: file)) == module.patchedHash
                } &&
                containedFile(wine, in: root) && containedFile(root.appendingPathComponent(loader), in: root) &&
                files.isExecutableFile(atPath: wine.path) &&
                files.contentsEqual(atPath: wine.path, andPath: source.appendingPathComponent("bin/wine").path) &&
                files.contentsEqual(atPath: root.appendingPathComponent(loader).path,
                                    andPath: source.appendingPathComponent(loader).path)
        }
    }

    private static func crossOverSource(for wine: URL) -> (root: URL, version: String)? {
        let root = wine.deletingLastPathComponent().deletingLastPathComponent().resolvingSymlinksInPath()
        let info = root.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Info.plist")
        guard let plist = NSDictionary(contentsOf: info), plist["CFBundleIdentifier"] as? String == Launcher.crossOverID,
              let version = plist["CFBundleVersion"] as? String, !version.isEmpty else { return nil }
        return (root, version)
    }

    static func supportedSource(for wine: URL) -> URL? {
        guard let source = crossOverSource(for: wine), source.version == build else { return nil }
        return source.root
    }

    // Changing a patched module gives the next release a different cache key.
    // Only inspect the tree of the server that actually holds the prefix lock.
    static func previousWine(forServer server: URL, matching wine: URL, in cache: URL = cache) -> URL? {
        let root = server.deletingLastPathComponent().deletingLastPathComponent()
        let key = root.lastPathComponent.utf8
        var info = stat()
        guard key.count == 64, key.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              root.deletingLastPathComponent().path == cache.resolvingSymlinksInPath().path,
              server.path == root.appendingPathComponent("bin/wineserver").resolvingSymlinksInPath().path,
              lstat(root.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid(),
              let source = crossOverSource(for: wine) else { return nil }
        // CrossOver's bin is itself a link to "CrossOver-Hosted Application".
        for path in ["bin/wineserver", "bin/wine", loader] {
            let file = root.appendingPathComponent(path)
            let original = source.root.appendingPathComponent(path).resolvingSymlinksInPath()
            let resolved = file.resolvingSymlinksInPath()
            guard lstat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
                  resolved.pathComponents.starts(with: root.pathComponents),
                  resolved.pathComponents.dropFirst(root.pathComponents.count) ==
                      original.pathComponents.dropFirst(source.root.pathComponents.count),
                  files.contentsEqual(atPath: file.path, andPath: original.path)
            else { return nil }
        }
        return root.appendingPathComponent("bin/wine")
    }

    // macOS can assign a new st_dev after a reboot or remount. Keep the
    // volume boundary without rebuilding an unchanged Wine tree each time.
    static func fileIdentity(_ s: stat, volumeUUID: String?) -> String {
        let volume = volumeUUID ?? String(s.st_dev)
        return "\(volume):\(s.st_ino):\(s.st_size):\(s.st_mtimespec.tv_sec):\(s.st_mtimespec.tv_nsec)"
    }

    static func installation(for wine: URL, useInput: Bool = true, in cache: URL = cache) -> Installation? {
        guard let (root, version) = crossOverSource(for: wine) else { return nil }
        let modules = Module.allCases.filter { module in
            version == build && (module != .input || useInput) &&
                (try? AppRelease.sha256(of: root.appendingPathComponent(module.path))) == module.originalHash
        }
        // The player-display fix has its own compatibility check. It must work
        // even without the optional IME, Dock and video payloads.
        let builtin = root.appendingPathComponent(kernel)
        guard containedFile(builtin, in: root), let image = try? Data(contentsOf: builtin) else { return nil }
        let alreadyFixed = BottleProcessMemory.isPatched(image)
        let fixed = alreadyFixed ? nil : BottleProcessMemory.patchedImage(image)
        guard !modules.isEmpty || fixed != nil || alreadyFixed else { return nil }
        let kernelHash = SHA256.hash(data: fixed ?? image).map { String(format: "%02x", $0) }.joined()
        // Key by the expected private bytes too. Never reuse an older cache
        // that predated private kernelbase preparation or another repair.
        var identity = [root.path, version, kernel + ":" + kernelHash] + modules.map { $0.path + ":" + $0.patchedHash }
        for name in ["bin/wine", loader, kernel] {
            var s = stat()
            let file = root.appendingPathComponent(name)
            guard stat(file.path, &s) == 0 else { return nil }
            let uuid = try? file.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
            identity.append(fileIdentity(s, volumeUUID: uuid))
        }
        let key = SHA256.hash(data: Data(identity.joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined()
        return Installation(source: root, target: cache.appendingPathComponent(key, isDirectory: true),
                            modules: modules, kernelHash: kernelHash)
    }

    static func prepare(_ install: Installation) throws -> URL {
        let parent = install.target.deletingLastPathComponent()
        try files.createDirectory(at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let lock = open(parent.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard lock >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        defer { close(lock) }
        guard flock(lock, LOCK_EX) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        // Winemac looks two levels above CX_ROOT, outside the cloned runtime.
        // Repair existing copies too, without rebuilding the whole Wine tree.
        try prepareIconMask(for: install)
        if install.ready() { return install.wine }

        let stage = parent.appendingPathComponent(".prepare-" + UUID().uuidString, isDirectory: true)
        defer { try? files.removeItem(at: stage) }
        // Clone the entire tree in one APFS operation. Keep the per-file
        // fallback for other file systems or a CrossOver on another volume.
        let flags = copyfile_flags_t(COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_NOFOLLOW | COPYFILE_CLONE)
        guard clonefile(install.source.path, stage.path, UInt32(CLONE_NOFOLLOW)) == 0 ||
                copyfile(install.source.path, stage.path, nil, flags) == 0 else {
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
        // The clone may inherit a read-only directory. Only grant the owner
        // write access inside this unpublished tree, never in CrossOver.app.
        func replace(_ file: URL, with data: Data) throws {
            guard containedFile(file, in: stage) else { throw failure("Wine 副本中的元件路徑異常。") }
            let dir = file.deletingLastPathComponent()
            let mode = (try files.attributesOfItem(atPath: dir.path)[.posixPermissions] as? NSNumber)?.intValue ?? 0o755
            try files.setAttributes([.posixPermissions: mode | 0o700], ofItemAtPath: dir.path)
            try data.write(to: file, options: .atomic)
        }
        let builtin = stage.appendingPathComponent(kernel)
        guard containedFile(builtin, in: stage) else { throw failure("Wine 副本缺少 kernelbase.dll。") }
        if try AppRelease.sha256(of: builtin) != install.kernelHash {
            guard let fixed = BottleProcessMemory.patchedImage(try Data(contentsOf: builtin)) else {
                throw failure("CrossOver 的 kernelbase.dll 已改變。")
            }
            try replace(builtin, with: fixed)
        }
        for module in install.modules {
            guard let payload = module.payload, regular(payload), try AppRelease.sha256(of: payload) == module.patchedHash else {
                throw failure("啟動器內的台服相容元件不完整。")
            }
            let output = stage.appendingPathComponent(module.path)
            guard containedFile(output, in: stage),
                  try AppRelease.sha256(of: output) == module.originalHash else { throw failure("CrossOver 的元件已改變。") }
            try replace(output, with: Data(contentsOf: payload))
        }
        guard install.ready(at: stage) else { throw failure("無法核對本機的 Wine 副本。") }
        if files.fileExists(atPath: install.target.path) {
            guard renameatx_np(AT_FDCWD, stage.path, AT_FDCWD, install.target.path, UInt32(RENAME_SWAP)) == 0 else {
                throw POSIXError(.init(rawValue: errno) ?? .EIO)
            }
        } else {
            try files.moveItem(at: stage, to: install.target)
        }
        return install.wine
    }

    private static func prepareIconMask(for install: Installation) throws {
        func resources(_ root: URL) -> URL {
            root.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources")
        }
        let source = resources(install.source).appendingPathComponent("app-icon-roundrect-mask.png")
        guard regular(source) else { return }
        let directory = resources(install.target)
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        var info = stat()
        guard lstat(directory.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let mask = directory.appendingPathComponent(source.lastPathComponent)
        if regular(mask), files.contentsEqual(atPath: mask.path, andPath: source.path) { return }
        try Data(contentsOf: source).write(to: mask, options: .atomic)
    }
}

import CryptoKit
import Darwin
import Foundation

/// The game loads CrossOver's builtin imm32. Select its Wine runtime only for
/// this launch, so CrossOver itself and other bottles keep their own defaults.
enum ZhuyinRuntime {
    static let build = "26.3.0.39832"
    static let patchedHash: String = {
        guard let file = Bundle.main.url(forResource: "WineIME-SHA256", withExtension: "txt"),
              let manifest = try? String(contentsOf: file, encoding: .utf8) else { return "" }
        return AppRelease.expectedDigest(in: manifest, for: "imm32.dll") ?? ""
    }()
    private static let originalHash = "c5b2908365fb11f110fc57e284c7cef2e1ce77728be804b3b265516d80d719ef"
    private static let dll = "lib/wine/x86_64-windows/imm32.dll"
    private static let loader = "lib/wine/x86_64-unix/wine"
    private static let files = FileManager.default

    static var cache: URL {
        files.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("io.github.kimi7011.mabinogi-mobile-macos/wine-ime", isDirectory: true)
    }

    private static func regular(_ file: URL) -> Bool {
        var info = stat()
        return lstat(file.path, &info) == 0 && info.st_mode & S_IFMT == S_IFREG
    }

    private static func failure(_ message: String) -> NSError {
        NSError(domain: "Mabinogi.WineIME", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    struct Installation {
        let source: URL
        let target: URL
        var wine: URL { target.appendingPathComponent("bin/wine") }

        func ready() -> Bool {
            let input = target.appendingPathComponent(dll)
            var dir = stat()
            return lstat(target.path, &dir) == 0 && dir.st_mode & S_IFMT == S_IFDIR &&
                regular(input) && (try? AppRelease.sha256(of: input)) == patchedHash &&
                files.isExecutableFile(atPath: wine.path) &&
                files.contentsEqual(atPath: wine.path, andPath: source.appendingPathComponent("bin/wine").path) &&
                files.contentsEqual(atPath: target.appendingPathComponent(loader).path,
                                    andPath: source.appendingPathComponent(loader).path)
        }
    }

    static func installation(for wine: URL, in cache: URL = cache) -> Installation? {
        let root = wine.deletingLastPathComponent().deletingLastPathComponent().resolvingSymlinksInPath()
        let info = root.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Info.plist")
        guard let plist = NSDictionary(contentsOf: info), plist["CFBundleIdentifier"] as? String == Launcher.crossOverID,
              plist["CFBundleVersion"] as? String == build,
              (try? AppRelease.sha256(of: root.appendingPathComponent(dll))) == originalHash else { return nil }
        // Replacing or updating CrossOver at the same path must invalidate a
        // previous copy, including the launcher's existing kernelbase update.
        var identity = [root.path, build, patchedHash]
        for name in ["bin/wine", loader, "lib/wine/x86_64-windows/kernelbase.dll"] {
            var s = stat()
            guard stat(root.appendingPathComponent(name).path, &s) == 0 else { return nil }
            identity.append("\(s.st_dev):\(s.st_ino):\(s.st_size):\(s.st_mtimespec.tv_sec):\(s.st_mtimespec.tv_nsec)")
        }
        let key = SHA256.hash(data: Data(identity.joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined()
        return Installation(source: root, target: cache.appendingPathComponent(key, isDirectory: true))
    }

    static func prepare(_ install: Installation, payload: URL) throws -> URL {
        guard regular(payload), try AppRelease.sha256(of: payload) == patchedHash else {
            throw failure("啟動器內的繁體注音元件不完整。")
        }
        let parent = install.target.deletingLastPathComponent()
        try files.createDirectory(at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let lock = open(parent.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard lock >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        defer { close(lock) }
        guard flock(lock, LOCK_EX) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        if install.ready() { return install.wine }

        let stage = parent.appendingPathComponent(".prepare-" + UUID().uuidString, isDirectory: true)
        defer { try? files.removeItem(at: stage) }
        // APFS shares data blocks. copyfile also supports a regular copy when
        // the installed app and the user's cache are on different volumes.
        let flags = copyfile_flags_t(COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_NOFOLLOW | COPYFILE_CLONE)
        guard copyfile(install.source.path, stage.path, nil, flags) == 0 else {
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
        let output = stage.appendingPathComponent(dll)
        guard regular(output), output.resolvingSymlinksInPath().pathComponents.starts(with: stage.resolvingSymlinksInPath().pathComponents),
              try AppRelease.sha256(of: output) == originalHash else { throw failure("CrossOver 的輸入元件已改變。") }
        // The source CrossOver can be owned by an administrator. Make just the
        // parent in our copy writable so the atomic replacement works there.
        let dir = output.deletingLastPathComponent()
        let mode = (try files.attributesOfItem(atPath: dir.path)[.posixPermissions] as? NSNumber)?.intValue ?? 0o755
        try files.setAttributes([.posixPermissions: mode | 0o700], ofItemAtPath: dir.path)
        try Data(contentsOf: payload).write(to: output, options: .atomic)
        guard Installation(source: install.source, target: stage).ready() else { throw failure("無法核對本機的 Wine 副本。") }
        if files.fileExists(atPath: install.target.path) {
            guard renameatx_np(AT_FDCWD, stage.path, AT_FDCWD, install.target.path, UInt32(RENAME_SWAP)) == 0 else {
                throw POSIXError(.init(rawValue: errno) ?? .EIO)
            }
        } else {
            try files.moveItem(at: stage, to: install.target)
        }
        return install.wine
    }
}

import CryptoKit
import Darwin
import Foundation

/// Prepare the Taiwan launch's private Wine copy with supported input and Dock modules.
enum ZhuyinRuntime {
    static let build = "26.3.0.39832"
    enum Module: CaseIterable {
        case input, dock

        var path: String {
            self == .input ? "lib/wine/x86_64-windows/imm32.dll" : "lib/wine/x86_64-unix/winemac.so"
        }
        var originalHash: String {
            self == .input ? "c5b2908365fb11f110fc57e284c7cef2e1ce77728be804b3b265516d80d719ef" :
                "a46e1c63a5096210626d64ef6c62ddea7632f95dbcf437b1a3bf006d43dcf532"
        }
        var payload: URL? {
            self == .input ? Bundle.main.url(forResource: "WineIME", withExtension: "dll") :
                Bundle.main.url(forResource: "WineDock", withExtension: "so")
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
        let modules: [Module]
        var wine: URL { target.appendingPathComponent("bin/wine") }

        func ready() -> Bool {
            var dir = stat()
            return lstat(target.path, &dir) == 0 && dir.st_mode & S_IFMT == S_IFDIR &&
                modules.allSatisfy { module in
                    let file = target.appendingPathComponent(module.path)
                    return regular(file) && (try? AppRelease.sha256(of: file)) == module.patchedHash
                } &&
                files.isExecutableFile(atPath: wine.path) &&
                files.contentsEqual(atPath: wine.path, andPath: source.appendingPathComponent("bin/wine").path) &&
                files.contentsEqual(atPath: target.appendingPathComponent(loader).path,
                                    andPath: source.appendingPathComponent(loader).path)
        }
    }

    static func supportedSource(for wine: URL) -> URL? {
        let root = wine.deletingLastPathComponent().deletingLastPathComponent().resolvingSymlinksInPath()
        let info = root.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Info.plist")
        guard let plist = NSDictionary(contentsOf: info), plist["CFBundleIdentifier"] as? String == Launcher.crossOverID,
              plist["CFBundleVersion"] as? String == build else { return nil }
        return root
    }

    static func installation(for wine: URL, useInput: Bool = true, in cache: URL = cache) -> Installation? {
        guard let root = supportedSource(for: wine) else { return nil }
        let modules = Module.allCases.filter { module in
            (module != .input || useInput) &&
                (try? AppRelease.sha256(of: root.appendingPathComponent(module.path))) == module.originalHash
        }
        guard !modules.isEmpty else { return nil }
        // Replacing or updating CrossOver at the same path must invalidate a
        // previous copy, including the launcher's existing kernelbase update.
        var identity = [root.path, build] + modules.map { $0.path + ":" + $0.patchedHash }
        for name in ["bin/wine", loader, "lib/wine/x86_64-windows/kernelbase.dll"] {
            var s = stat()
            guard stat(root.appendingPathComponent(name).path, &s) == 0 else { return nil }
            identity.append("\(s.st_dev):\(s.st_ino):\(s.st_size):\(s.st_mtimespec.tv_sec):\(s.st_mtimespec.tv_nsec)")
        }
        let key = SHA256.hash(data: Data(identity.joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined()
        return Installation(source: root, target: cache.appendingPathComponent(key, isDirectory: true), modules: modules)
    }

    static func prepare(_ install: Installation) throws -> URL {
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
        for module in install.modules {
            guard let payload = module.payload, regular(payload), try AppRelease.sha256(of: payload) == module.patchedHash else {
                throw failure("啟動器內的台服相容元件不完整。")
            }
            let output = stage.appendingPathComponent(module.path)
            guard regular(output), output.resolvingSymlinksInPath().pathComponents.starts(with: stage.resolvingSymlinksInPath().pathComponents),
                  try AppRelease.sha256(of: output) == module.originalHash else { throw failure("CrossOver 的元件已改變。") }
            let dir = output.deletingLastPathComponent()
            let mode = (try files.attributesOfItem(atPath: dir.path)[.posixPermissions] as? NSNumber)?.intValue ?? 0o755
            try files.setAttributes([.posixPermissions: mode | 0o700], ofItemAtPath: dir.path)
            try Data(contentsOf: payload).write(to: output, options: .atomic)
        }
        guard Installation(source: install.source, target: stage, modules: install.modules).ready() else { throw failure("無法核對本機的 Wine 副本。") }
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

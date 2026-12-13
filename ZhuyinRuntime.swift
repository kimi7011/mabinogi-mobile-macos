import CryptoKit
import Darwin
import Foundation

/// Prepare the Taiwan launch's private Wine copy with supported input, Dock and video modules.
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

    // macOS can assign a new st_dev after a reboot or remount. Keep the
    // volume boundary without rebuilding an unchanged Wine tree each time.
    static func fileIdentity(_ s: stat, volumeUUID: String?) -> String {
        let volume = volumeUUID ?? String(s.st_dev)
        return "\(volume):\(s.st_ino):\(s.st_size):\(s.st_mtimespec.tv_sec):\(s.st_mtimespec.tv_nsec)"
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
            let file = root.appendingPathComponent(name)
            guard stat(file.path, &s) == 0 else { return nil }
            let uuid = try? file.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
            identity.append(fileIdentity(s, volumeUUID: uuid))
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

import AppKit
import CoreGraphics
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

enum AppIcon {
    enum RenderError: LocalizedError {
        case invalidArtwork
        case cannotRender

        var errorDescription: String? {
            switch self {
            case .invalidArtwork: return "圖示來源必須是邊長 512 至 2048 像素且大小未超過 4 MiB 的正方形 PNG、JPEG 或 WebP。"
            case .cannotRender: return "無法產生 macOS 圖示。"
            }
        }
    }

    static func makeIconset(from input: URL, at output: URL) throws {
        let maximumSize = 4 * 1024 * 1024
        let artworkTypes = [UTType.png.identifier, UTType.jpeg.identifier, UTType.webP.identifier]
        let metadata = try input.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard metadata.isRegularFile == true, let fileSize = metadata.fileSize,
              (1...maximumSize).contains(fileSize),
              let source = CGImageSourceCreateWithURL(input as CFURL, nil),
              let type = CGImageSourceGetType(source), artworkTypes.contains(type as String),
              CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              (512...2048).contains(width),
              properties[kCGImagePropertyPixelHeight] as? Int == width,
              let artwork = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw RenderError.invalidArtwork
        }

        let files = FileManager.default
        try files.createDirectory(at: output, withIntermediateDirectories: false)
        do {
            for size in [16, 32, 128, 256, 512] {
                try render(artwork, side: size, to: output.appendingPathComponent("icon_\(size)x\(size).png"))
                try render(artwork, side: size * 2, to: output.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
            }
        } catch {
            try? files.removeItem(at: output)
            throw error
        }
    }

    private static func render(_ artwork: CGImage, side: Int, to file: URL) throws {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw RenderError.cannotRender
        }
        let extent = CGFloat(side) * 0.8046875
        let inset = (CGFloat(side) - extent) / 2
        let box = CGRect(x: inset, y: inset, width: extent, height: extent)
        let radius = extent * 0.21
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.interpolationQuality = .high
        context.addPath(CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.clip()
        context.draw(artwork, in: box)

        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw RenderError.cannotRender
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw RenderError.cannotRender }
    }
}

struct NexonBottle {
    let directory: URL
    let programFiles: String

    var name: String { directory.lastPathComponent }
    var root: URL { directory.deletingLastPathComponent() }
    var clientDirectory: URL {
        directory.appendingPathComponent("drive_c/\(programFiles)/Nexon/Nexon Launcher/bin/nexon_client")
    }
    var executable: URL { clientDirectory.appendingPathComponent("nexon_client.exe") }
    private var windowsLauncher: String { "C:\\\(programFiles)\\Nexon\\Nexon Launcher" }
    private var windowsLauncherBin: String { windowsLauncher + "\\bin" }
    var windowsRuntime: String { windowsLauncher + "\\nexon_runtime.exe" }
    var windowsClient: String { windowsLauncherBin + "\\nexon_client\\nexon_client.exe" }
    var windowsFrontEnd: String { windowsLauncherBin + "\\front_end" }
    var taiwanGameExecutable: URL {
        directory.appendingPathComponent("drive_c/Nexon/Library/MabinogiMobile_TW/appdata/MabinogiMobile.exe")
    }
    var taiwanToyWebViewHelper: URL {
        directory.appendingPathComponent(
            "drive_c/Nexon/Library/MabinogiMobile_TW/appdata/MabinogiMobile_Data/Plugins/x86_64/ToyWebView/cefhelper.exe")
    }
    var taiwanVuplexChromiumDirectory: URL {
        directory.appendingPathComponent(
            "drive_c/Nexon/Library/MabinogiMobile_TW/appdata/MabinogiMobile_Data/Plugins/x86_64/VuplexWebViewChromium",
            isDirectory: true)
    }
    var taiwanVuplexWebViewExecutable: URL {
        taiwanVuplexChromiumDirectory.appendingPathComponent("Vuplex WebView.exe")
    }
    var taiwanBootConfig: URL {
        directory.appendingPathComponent(
            "drive_c/Nexon/Library/MabinogiMobile_TW/appdata/MabinogiMobile_Data/boot.config")
    }
    var windowsSystem32: URL {
        directory.appendingPathComponent("drive_c/windows/system32")
    }
    var hasTaiwanGame: Bool {
        guard let metadata = try? taiwanGameExecutable.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]) else {
            return false
        }
        return metadata.isRegularFile == true && (metadata.fileSize ?? 0) > 0
    }
}

enum BottleBootConfig {
    /// Official PC client ships mobile-oriented shader chunk limits that stall character loads on Mac.
    static func recommendedShaderChunks(memoryBytes: UInt64 = ProcessInfo.processInfo.physicalMemory) -> Int {
        let gib = Int(memoryBytes / 1_073_741_824)
        if gib >= 30 { return 0 }
        if gib >= 14 { return 16 }
        if gib >= 6 { return 8 }
        return 4
    }

    static func recommendedJobWorkers(processors: Int = ProcessInfo.processInfo.activeProcessorCount) -> Int {
        min(8, max(4, processors / 2))
    }

    static func configurationOptimizing(_ source: String, chunks: Int, workers: Int) -> String {
        var values: [String: String] = [:]
        var order: [String] = []
        for raw in source.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            if line.hasPrefix("#") {
                order.append(line)
                continue
            }
            let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let key = String(parts[0])
            let value = parts.count > 1 ? String(parts[1]) : ""
            if values[key] == nil { order.append(key) }
            values[key] = value
        }

        let updates = [
            "max-chunks-per-shader": "\(chunks)",
            "job-worker-count": "\(workers)",
            "gpu-skinning": "1",
            "gfx-enable-gfx-jobs": "1",
            "gfx-enable-native-gfx-jobs": "1",
        ]
        for (key, value) in updates {
            if values[key] == nil { order.append(key) }
            values[key] = value
        }

        let lines = order.map { key in
            values[key].map { "\(key)=\($0)" } ?? key
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func apply(to bottle: NexonBottle) throws {
        let chunks = recommendedShaderChunks()
        let workers = recommendedJobWorkers()
        try bottle.requireContainedDirectory(bottle.taiwanBootConfig.deletingLastPathComponent())
        try updateSettings(at: bottle.taiwanBootConfig) {
            configurationOptimizing($0, chunks: chunks, workers: workers)
        }
    }
}

/// Retry once if CrossOver or the game saved a newer configuration during the edit.
private func updateSettings(at file: URL, edit: (String) -> String) throws {
    for _ in 0..<2 {
        let resource = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard resource.isRegularFile == true, resource.isSymbolicLink != true else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let original = try Data(contentsOf: file)
        guard let source = String(data: original, encoding: .utf8) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        let updated = Data(edit(source).utf8)
        guard updated != original else { return }
        guard FileManager.default.isWritableFile(atPath: file.path) else { throw CocoaError(.fileWriteNoPermission) }
        guard try Data(contentsOf: file) == original else { continue }
        try updated.write(to: file, options: .atomic)
        return
    }
    throw CocoaError(.fileWriteUnknown)
}

enum BottleVideoClips {
    /// Official TW CDN for lobby trailers / thumbnails (MMVideoClipDownloader).
    static let cdnBase = "https://mabinogimigv-tw.dn.nexoncdn.co.kr/Live_TW/Public/VideoClips"
    private static let downloadingSuffix = ".mp4.downloading"
    private static let curlPath = "/usr/bin/curl"

    static func videoClipsRoots(in bottle: NexonBottle) -> [URL] {
        let users = bottle.directory.appendingPathComponent("drive_c/users")
        guard let accounts = try? FileManager.default.contentsOfDirectory(
            at: users, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        ) else { return [] }
        var roots: [URL] = []
        for account in accounts {
            let localLow = account.appendingPathComponent("AppData/LocalLow/devCAT")
            guard let studios = try? FileManager.default.contentsOfDirectory(
                at: localLow, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
            ) else { continue }
            for studio in studios {
                let clips = studio.appendingPathComponent("VideoClips")
                var isDirectory: ObjCBool = false
                if FileManager.default.fileExists(atPath: clips.path, isDirectory: &isDirectory),
                   isDirectory.boolValue, (try? bottle.requireContainedDirectory(clips)) != nil {
                    roots.append(clips)
                }
            }
        }
        return roots
    }

    static func finalMP4URL(from downloading: URL) -> URL? {
        let name = downloading.lastPathComponent
        guard name.hasSuffix(downloadingSuffix) else { return nil }
        return downloading.deletingLastPathComponent()
            .appendingPathComponent(String(name.dropLast(".downloading".count)))
    }

    static func relativeClipPath(from downloading: URL, root: URL) -> String? {
        guard let final = finalMP4URL(from: downloading) else { return nil }
        // Directory enumeration can expand /var to /private/var.
        let base = root.resolvingSymlinksInPath().pathComponents
        let parent = final.deletingLastPathComponent().resolvingSymlinksInPath().pathComponents
        guard parent.starts(with: base) else { return nil }
        return (parent.dropFirst(base.count) + [final.lastPathComponent]).joined(separator: "/")
    }

    static func cdnURL(forRelativePath relative: String) -> URL? {
        URL(string: cdnBase + "/" + relative)
    }

    static func mp4PayloadComplete(at file: URL, transferComplete: Bool = false) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd(), size >= 16 else { return false }
        var offset: UInt64 = 0
        var hasMovie = false, hasMedia = false
        while offset + 8 <= size {
            do { try handle.seek(toOffset: offset) } catch { return false }
            guard let header = try? handle.read(upToCount: 16), header.count >= 8 else { return false }
            let size32 = header.prefix(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).bigEndian }
            let type = String(decoding: header[4..<8], as: UTF8.self)
            var boxSize = UInt64(size32)
            var headerLength: UInt64 = 8
            if size32 == 1 {
                guard header.count >= 16 else { return false }
                boxSize = header.subdata(in: 8..<16).withUnsafeBytes { $0.loadUnaligned(as: UInt64.self).bigEndian }
                headerLength = 16
            } else if size32 == 0 {
                boxSize = size - offset
            }
            guard boxSize >= headerLength, boxSize <= size - offset else { return false }
            // moov can follow mdat. Check the entire file, including trailing
            // boxes. An unbounded last box cannot prove a transfer finished.
            if size32 == 0 && !transferComplete { return false }
            if type == "moov" && boxSize > headerLength { hasMovie = true }
            if type == "mdat" && boxSize > headerLength { hasMedia = true }
            offset += boxSize
        }
        return offset == size && hasMovie && hasMedia
    }

    @discardableResult
    static func resumeDownload(from remote: URL, to partial: URL) -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: curlPath)
        task.arguments = [
            "--disable", "-fsSL", "--globoff", "--proto", "=https",
            "--connect-timeout", "5", "--max-time", "45",
            "-C", "-", "-o", partial.path, remote.absoluteString,
        ]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        do {
            try task.run()
            task.waitUntilExit()
            return task.terminationStatus == 0
        } catch {
            return false
        }
    }

    private struct ClipState: Equatable {
        let inode: ino_t
        let size: off_t
        let modified: Int
        let nanoseconds: Int

        init?(_ url: URL) {
            var info = stat()
            guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
            inode = info.st_ino
            size = info.st_size
            modified = info.st_mtimespec.tv_sec
            nanoseconds = info.st_mtimespec.tv_nsec
        }
    }

    // Unity can resume a clip itself while Wine starts. Never pass its live
    // download to curl or overwrite a newer file with an earlier repair.
    static func recoverIncompleteDownloads(in bottle: NexonBottle,
                                           resume: (URL, URL) -> Bool = resumeDownload) {
        let fm = FileManager.default
        for root in videoClipsRoots(in: bottle) {
            guard let files = fm.enumerator(at: root, includingPropertiesForKeys: [],
                                            options: [.skipsHiddenFiles]) else { continue }
            for case let file as URL in files {
                guard let final = finalMP4URL(from: file),
                      let relative = relativeClipPath(from: file, root: root),
                      let remote = cdnURL(forRelativePath: relative),
                      let partial = ClipState(file) else { continue }
                let prior = ClipState(final)
                if prior != nil, mp4PayloadComplete(at: final, transferComplete: true) { continue }
                let stage = file.deletingLastPathComponent().appendingPathComponent(".mabi-" + UUID().uuidString)
                defer { try? fm.removeItem(at: stage) }
                do {
                    try fm.copyItem(at: file, to: stage)
                    guard ClipState(stage) != nil, ClipState(file) == partial else { continue }
                    if !mp4PayloadComplete(at: stage) {
                        guard resume(remote, stage), mp4PayloadComplete(at: stage, transferComplete: true) else { continue }
                    }
                    guard ClipState(file) == partial, ClipState(final) == prior else { continue }
                    if prior == nil {
                        try fm.moveItem(at: stage, to: final)
                    } else {
                        guard rename(stage.path, final.path) == 0 else { continue }
                    }
                    if ClipState(file) == partial { try fm.removeItem(at: file) }
                } catch {
                    // A missing or busy clip can be retried on the next launch.
                    continue
                }
            }
        }
    }
}

private extension NexonBottle {
    func requireContainedDirectory(_ folder: URL) throws {
        let root = directory.resolvingSymlinksInPath().pathComponents
        let resolved = folder.resolvingSymlinksInPath().pathComponents
        guard resolved.count > root.count, resolved.starts(with: root) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
    }
}

enum BottleWebView {
    static let originalName = "cefhelper.mabinogi-original.exe"
    /// Stale DXVK/wined3d copies beside CEF break DXMT shared textures with Unity.
    private static let graphicsProxyNames = ["d3d11.dll", "dxgi.dll", "d3d9.dll", "d3d10.dll", "d3d10core.dll", "d3d12.dll"]

    private static func wrapperURL(_ name: String) -> URL? {
        let fm = FileManager.default
        if let bundled = Bundle.main.url(forResource: name, withExtension: "pe"),
           fm.isReadableFile(atPath: bundled.path) { return bundled }
        let beside = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
            .appendingPathComponent(name + ".pe")
        if fm.isReadableFile(atPath: beside.path) { return beside }
        let support = URL(fileURLWithPath: #file).deletingLastPathComponent()
            .appendingPathComponent("Support/" + name + ".pe")
        return fm.isReadableFile(atPath: support.path) ? support : nil
    }

    static func isInstalledWrapper(at helper: URL, source: URL? = wrapperURL("cefhelper-wrapper")) -> Bool {
        guard let source else { return false }
        return FileManager.default.contentsEqual(atPath: helper.path, andPath: source.path)
    }

    // A wrapper from a different build still targets the same backup name.
    // Never save it as the original or it will repeatedly launch itself.
    private static func originalData(at file: URL) throws -> Data? {
        var info = stat()
        guard lstat(file.path, &info) == 0 else {
            if errno == ENOENT { return nil }
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
        guard info.st_mode & S_IFMT == S_IFREG else { throw CocoaError(.fileWriteInvalidFileName) }
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        guard !data.isEmpty, data.range(of: Data(".mabinogi-original.exe".utf8)) == nil else { return nil }
        return data
    }

    private static func installWrapper(_ source: URL, at executable: URL, backup: URL, fallback: URL? = nil) throws {
        if try originalData(at: backup) == nil {
            guard let original = try originalData(at: executable) ?? fallback.flatMap({ try originalData(at: $0) }) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            try original.write(to: backup, options: .atomic)
        }
        guard !isInstalledWrapper(at: executable, source: source) else { return }
        try Data(contentsOf: source).write(to: executable, options: .atomic)
    }

    private static func removeGraphicsProxies(from directory: URL) throws {
        for name in graphicsProxyNames {
            let target = directory.appendingPathComponent(name)
            var info = stat()
            guard lstat(target.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { continue }
            // unlink cannot recursively remove an unrelated directory.
            if unlink(target.path) != 0 && errno != ENOENT { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        }
    }

    private static func configureWineBrowser(in bottle: NexonBottle) throws {
        let file = bottle.directory.appendingPathComponent("user.reg")
        guard FileManager.default.isReadableFile(atPath: file.path) else { return }
        var text = try String(contentsOf: file, encoding: .utf8)
        // Route ShellExecute through macOS if the in-game CEF surface stays blank.
        let browserSection = "[Software\\\\Wine\\\\WineBrowser]"
        guard !text.contains(browserSection) else { return }
        if !text.hasSuffix("\n") { text += "\n" }
        text += """

        \(browserSection) \(Int(Date().timeIntervalSince1970))
        "Browsers"="open,/usr/bin/open,safari,firefox,chrome,chromium,mozilla"

        """
        try text.write(to: file, atomically: true, encoding: .utf8)
    }

    /// Game ships `Vuplex WebView.vuplex` but the plugin looks for `Vuplex WebView.exe`.
    private static func ensureVuplexExecutable(in bottle: NexonBottle) throws {
        let dir = bottle.taiwanVuplexChromiumDirectory
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: dir.path, isDirectory: &isDirectory), isDirectory.boolValue else { return }
        try bottle.requireContainedDirectory(dir)
        let exe = bottle.taiwanVuplexWebViewExecutable
        let vuplex = dir.appendingPathComponent("Vuplex WebView.vuplex")
        if !fm.isReadableFile(atPath: exe.path), fm.isReadableFile(atPath: vuplex.path) {
            try fm.copyItem(at: vuplex, to: exe)
        }
        guard let wrapper = wrapperURL("vuplex-wrapper"),
              let meta = try? exe.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              meta.isRegularFile == true, meta.isSymbolicLink != true else { return }
        try installWrapper(wrapper, at: exe, backup: dir.appendingPathComponent("Vuplex WebView.mabinogi-original.exe"),
                           fallback: vuplex)
        try removeGraphicsProxies(from: dir)
    }

    static func apply(to bottle: NexonBottle) throws {
        guard let wrapper = wrapperURL("cefhelper-wrapper") else { throw CocoaError(.fileNoSuchFile) }
        let helper = bottle.taiwanToyWebViewHelper
        let toyDir = helper.deletingLastPathComponent()
        try bottle.requireContainedDirectory(toyDir)
        let meta = try helper.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard meta.isRegularFile == true, meta.isSymbolicLink != true else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        try ensureVuplexExecutable(in: bottle)
        try installWrapper(wrapper, at: helper, backup: toyDir.appendingPathComponent(originalName))
        try removeGraphicsProxies(from: toyDir)
        try configureWineBrowser(in: bottle)
    }
}

private enum BottleEnvironment {
    private static let sectionHeader = try! NSRegularExpression(pattern: #"^\[(.*)\][ \t]*(?:;[^\]]*)?$"#)

    static func setting(_ setting: String, for key: NSRegularExpression, in source: String,
                        merge: ((String) -> String)? = nil) -> String {
        var inEnvironment = false
        var environmentEnd: String.Index?
        var found = false
        var edits: [(range: NSRange, value: String)] = []
        source.enumerateSubstrings(in: source.startIndex..<source.endIndex, options: .byLines) { text, range, lineRange, _ in
            guard let text else { return }
            let line = text.trimmingCharacters(in: .whitespaces)
            if let header = sectionHeader.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) {
                inEnvironment = (line as NSString).substring(with: header.range(at: 1)).lowercased() == "environmentvariables"
            }
            guard inEnvironment else { return }
            environmentEnd = lineRange.upperBound
            guard let entry = key.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return }
            found = true
            let original = text as NSString
            let value: String
            if let merge {
                // The override pattern captures just the value, quoted or bare.
                let field = entry.range(at: 1).location != NSNotFound ? entry.range(at: 1) : entry.range(at: 2)
                value = original.replacingCharacters(in: field, with: merge(original.substring(with: field)))
            } else {
                let comment = entry.range(at: 2)
                value = original.substring(with: entry.range(at: 1)) + setting +
                    (comment.location == NSNotFound ? "" : original.substring(with: comment))
            }
            if value != text { edits.append((NSRange(range, in: source), value)) }
        }

        if found {
            guard !edits.isEmpty else { return source }
            let updated = NSMutableString(string: source)
            for edit in edits.reversed() { updated.replaceCharacters(in: edit.range, with: edit.value) }
            return updated as String
        }

        let newline = source.contains("\r\n") ? "\r\n" : "\n"
        let insertion = environmentEnd ?? source.endIndex
        let before = source[..<insertion]
        let separator = before.isEmpty || before.utf8.last == 10 ? "" : newline
        let header = environmentEnd == nil ? "[EnvironmentVariables]" + newline : ""
        return before + separator + header + setting + newline + source[insertion...]
    }
}

enum BottleGraphics {
    private static let backendSetting = try! NSRegularExpression(
        pattern: #"^([ \t]*)(?:"CX_GRAPHICS_BACKEND"|CX_GRAPHICS_BACKEND)[ \t]*=[ \t]*(?:"(?:[^"\\]|\\.)*"([ \t]*;.*)?[ \t]*|.*)$"#,
        options: .caseInsensitive
    )
    private static let dxmtSetting = #""CX_GRAPHICS_BACKEND" = "dxmt""#

    static func supportsDXMT(wine: URL) -> Bool {
#if arch(arm64)
        guard #available(macOS 14, *) else { return false }
        let root = wine.deletingLastPathComponent().deletingLastPathComponent()
        return ["lib", "lib64"].contains { path in
            let dxmt = root.appendingPathComponent("\(path)/dxmt", isDirectory: true)
            return ["x86_64-windows/d3d11.dll", "x86_64-windows/dxgi.dll", "x86_64-unix/winemetal.so"].allSatisfy {
                FileManager.default.isReadableFile(atPath: dxmt.appendingPathComponent($0).path)
            }
        }
#else
        return false
#endif
    }

    static func configurationSelectingDXMT(_ source: String) -> String {
        BottleEnvironment.setting(dxmtSetting, for: backendSetting, in: source)
    }

    static func applyDXMT(to bottle: NexonBottle) throws {
        try updateSettings(at: bottle.directory.appendingPathComponent("cxbottle.conf"), edit: configurationSelectingDXMT)
    }

    // DXMT parses semicolon-separated lines and matches the section against
    // the process basename. Never cap Nexon, CEF or another title in the bottle.
    static func limitGameFrames(in environment: inout [String: String], bottle: NexonBottle) {
        guard environment["DXMT_CONFIG"] == nil, environment["DXMT_CONFIG_FILE"] == nil,
              !FileManager.default.fileExists(atPath: bottle.taiwanGameExecutable
                .deletingLastPathComponent().appendingPathComponent("dxmt.conf").path),
              let settings = try? String(contentsOf: bottle.directory.appendingPathComponent("cxbottle.conf"), encoding: .utf8),
              !settings.localizedCaseInsensitiveContains("DXMT_CONFIG") else { return }
        environment["DXMT_CONFIG"] = "[MabinogiMobile.exe];d3d11.preferredMaxFrameRate=30"
    }
}

enum BottleMediaFoundation {
    /// Wine 11.0 with shared DXGI textures and a packed input for padded NV12 skill clips.
    /// Native modules load from the selected bottle, even if an older builtin is present.
    private static let dllNames = ["mfplat", "mfreadwrite"]
    private static let resourceSuffix = "-native.dll"
    private static let backupSuffix = ".mabinogi-original.dll"
    private static let overrideValue = "mfplat,mfreadwrite=n"

    static func bundledDLL(named name: String) -> URL? {
        let fileName = name + resourceSuffix
        let fm = FileManager.default
        if let bundled = Bundle.main.url(forResource: fileName, withExtension: nil),
           fm.isReadableFile(atPath: bundled.path) {
            return bundled
        }
        let beside = URL(fileURLWithPath: CommandLine.arguments[0])
            .deletingLastPathComponent()
            .appendingPathComponent(fileName)
        if fm.isReadableFile(atPath: beside.path) { return beside }
        let support = URL(fileURLWithPath: #file)
            .deletingLastPathComponent()
            .appendingPathComponent("Support/media/\(fileName)")
        return fm.isReadableFile(atPath: support.path) ? support : nil
    }

    static func isPatchedDLL(at file: URL, expected: URL) -> Bool {
        guard let installed = try? Data(contentsOf: file, options: [.mappedIfSafe]),
              let source = try? Data(contentsOf: expected, options: [.mappedIfSafe]) else {
            return false
        }
        return installed == source
    }

    private static let overrideSetting = try! NSRegularExpression(
        pattern: #"^[ \t]*(?:"WINEDLLOVERRIDES"|WINEDLLOVERRIDES)[ \t]*=[ \t]*(?:"((?:[^"\\]|\\.)*)"(?:[ \t]*;.*)?[ \t]*|(.*))$"#,
        options: .caseInsensitive
    )

    static func installPatchedDLLs(into directory: URL) throws {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw CocoaError(.fileNoSuchFile)
        }
        for name in dllNames {
            guard let bundled = bundledDLL(named: name) else {
                throw CocoaError(.fileNoSuchFile)
            }
            let target = directory.appendingPathComponent("\(name).dll")
            let backup = directory.appendingPathComponent("\(name)\(backupSuffix)")
            if isPatchedDLL(at: target, expected: bundled) { continue }
            if fm.fileExists(atPath: target.path), !fm.fileExists(atPath: backup.path) {
                try fm.copyItem(at: target, to: backup)
            }
            try Data(contentsOf: bundled).write(to: target, options: .atomic)
        }
    }

    static func apply(to bottle: NexonBottle) throws {
        try bottle.requireContainedDirectory(bottle.windowsSystem32)
        try installPatchedDLLs(into: bottle.windowsSystem32)
        try updateSettings(at: bottle.directory.appendingPathComponent("cxbottle.conf")) {
            BottleEnvironment.setting(#""WINEDLLOVERRIDES" = "\#(overrideValue)""#, for: overrideSetting, in: $0,
                                      merge: mergingOverrides)
        }
    }

    static func mergingOverrides(_ existing: String?) -> String {
        guard let existing, !existing.isEmpty, existing != "<undef>" else { return overrideValue }
        // Only replace our DLLs. One Wine rule can share a load order among
        // several modules, e.g. "mfplat,other=b,n".
        var kept = [String]()
        for rule in existing.split(separator: ";") {
            guard let equal = rule.firstIndex(of: "=") else { kept.append(String(rule)); continue }
            let names = rule[..<equal].split(separator: ",")
            let rest = names.filter { raw in
                var name = raw.trimmingCharacters(in: .whitespaces).lowercased()
                if name.hasSuffix(".dll") { name.removeLast(4) }
                return !dllNames.contains(name)
            }
            if !rest.isEmpty { kept.append(rest.joined(separator: ",") + rule[equal...]) }
        }
        kept.append(overrideValue)
        return kept.joined(separator: ";")
    }
}

enum BottleProcessMemory {
    /// Wine's K32GetProcessMemoryInfo never writes PROCESS_MEMORY_COUNTERS_EX.PrivateUsage, which Unity
    /// reads as "System Used Memory". The leftover stack value makes the game report critical memory
    /// pressure and stop promoting nearby players beyond floating names. The patch stores WorkingSetSize
    /// there when cb >= 0x50.
    static let backupName = "kernelbase.mabinogi-original.dll"
    private static let original: [UInt8?] = [
        0x48, 0x8d, 0xa4, 0x24, 0x00, 0x00, 0x00, 0x00, 0x53, 0x48, 0x81, 0xec, 0x90, 0x00, 0x00, 0x00,
        0x41, 0x83, 0xf8, 0x47, 0x48, 0x89, 0xd3, 0x77, 0x1f, 0x65, 0x48, 0x8b, 0x04, 0x25, 0x30, 0x00,
        0x00, 0x00, 0xc7, 0x40, 0x68, 0x7a, 0x00, 0x00, 0x00, 0x31, 0xc0, 0x48, 0x81, 0xc4, 0x90, 0x00,
        0x00, 0x00, 0x5b, 0xc3, 0x0f, 0x1f, 0x40, 0x00, 0x4c, 0x8d, 0x44, 0x24, 0x30, 0x41, 0xb9, 0x58,
        0x00, 0x00, 0x00, 0xba, 0x03, 0x00, 0x00, 0x00, 0x48, 0xc7, 0x44, 0x24, 0x20, 0x00, 0x00, 0x00,
        0x00, 0xff, 0x15, nil, nil, nil, nil, 0x85, 0xc0, 0x75, 0x45, 0x8b, 0x44, 0x24, 0x40, 0xc7,
        0x03, 0x48, 0x00, 0x00, 0x00, 0xf3, 0x0f, 0x6f, 0x44, 0x24, 0x48, 0xf3, 0x0f, 0x6f, 0x4c, 0x24,
        0x58, 0xf3, 0x0f, 0x6f, 0x54, 0x24, 0x68, 0x0f, 0x11, 0x43, 0x08, 0xf3, 0x0f, 0x6f, 0x5c, 0x24,
        0x78, 0x89, 0x43, 0x04, 0xb8, 0x01, 0x00, 0x00, 0x00, 0x0f, 0x11, 0x4b, 0x18,
    ]
    // mov [rsp+0x10], r8d (save cb in its home slot); nop
    private static let savedSize: [UInt8] = [0x44, 0x89, 0x44, 0x24, 0x10, 0x0f, 0x1f, 0x00]
    private static let successOffset = 0x84
    private static let resumeOffset = 0x89
    private static let caveSize = 29

    private static var patchedPattern: [UInt8?] {
        var pattern = original
        pattern.replaceSubrange(0..<savedSize.count, with: savedSize.map { Optional($0) })
        pattern.replaceSubrange(successOffset..<resumeOffset, with: [0xe9, nil, nil, nil, nil])
        return pattern
    }

    private static func offsets(of pattern: [UInt8?], in bytes: [UInt8]) -> [Int] {
        guard let first = pattern.first ?? nil, bytes.count >= pattern.count else { return [] }
        var result: [Int] = []
        for start in 0...(bytes.count - pattern.count) where bytes[start] == first {
            if pattern.indices.allSatisfy({ pattern[$0] == nil || bytes[start + $0] == pattern[$0] }) {
                result.append(start)
            }
        }
        return result
    }

    private static func rel32(from next: Int, to target: Int) -> [UInt8] {
        withUnsafeBytes(of: Int32(target - next).littleEndian, Array.init)
    }

    static func isPatched(_ image: Data) -> Bool {
        offsets(of: patchedPattern, in: [UInt8](image)).count == 1
    }

    /// Returns nil when the image is already patched or is not the known CrossOver kernelbase build.
    static func patchedImage(_ image: Data) -> Data? {
        var bytes = [UInt8](image)
        let matches = offsets(of: original, in: bytes)
        guard matches.count == 1, let start = matches.first else { return nil }
        // Unused int3 padding between functions, outside any .pdata range.
        var cave = (start + original.count + 15) & ~15
        let searchEnd = min(bytes.count - caveSize, start + 0x400)
        while cave <= searchEnd, !bytes[cave..<(cave + caveSize)].allSatisfy({ $0 == 0xcc }) { cave += 16 }
        guard cave <= searchEnd else { return nil }
        let stub: [UInt8] = [
            0x83, 0xbc, 0x24, 0xa8, 0x00, 0x00, 0x00, 0x4f, // cmp dword [rsp+0xa8], 0x4f
            0x76, 0x09,                                     // jbe set_result
            0x48, 0x8b, 0x44, 0x24, 0x50,                   // mov rax, [rsp+0x50] (WorkingSetSize)
            0x48, 0x89, 0x43, 0x48,                         // mov [rbx+0x48], rax (PrivateUsage)
            0xb8, 0x01, 0x00, 0x00, 0x00,                   // set_result: mov eax, 1
            0xe9,
        ] + rel32(from: cave + caveSize, to: start + resumeOffset)
        bytes.replaceSubrange(start..<(start + savedSize.count), with: savedSize)
        bytes.replaceSubrange((start + successOffset)..<(start + resumeOffset),
                              with: [0xe9] + rel32(from: start + resumeOffset, to: cave))
        bytes.replaceSubrange(cave..<(cave + caveSize), with: stub)
        return Data(bytes)
    }

    // Only the selected bottle needs a persistent backup. ZhuyinRuntime
    // prepares Wine's builtin DLL separately in its disposable staging tree.
    static func apply(to bottle: NexonBottle) throws {
        let directory = bottle.windowsSystem32
        try bottle.requireContainedDirectory(directory)
        let fm = FileManager.default
        let target = directory.appendingPathComponent("kernelbase.dll")
        guard fm.fileExists(atPath: target.path) else { return }
        // A link to a builtin belongs to Wine, not to this bottle.
        let type = try target.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard type.isRegularFile == true, type.isSymbolicLink == false else { return }
        let image = try Data(contentsOf: target)
        guard !isPatched(image), let patched = patchedImage(image) else { return }
        let backup = directory.appendingPathComponent(backupName)
        if !fm.fileExists(atPath: backup.path) {
            try fm.copyItem(at: target, to: backup)
        }
        try patched.write(to: target, options: .atomic)
    }
}

// Taiwan edition. Authentication URLs are passed as one argument and never logged.
enum Launcher {
    static let gameURL = "nxl://play/59826"
    static let crossOverDownloadURL = URL(string: "https://www.codeweavers.com/crossover/download")!
    static let nexonDownloadURL = URL(string: "https://download.nxfs.nexon.com/download-launcher?file=NexonLauncherSetup_TW.exe&product-id=59826")!
    static let flags = ["--disable-blink-features=TextDecoratingBox", "--disable-gpu", "--in-process-gpu"]
    static let crossOverID = "com.codeweavers.CrossOver"
    static let defaultBottles = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/CrossOver/Bottles", isDirectory: true)

    static func bottleRoot(configuredPath: String?) -> URL {
        guard let path = configuredPath, path.hasPrefix("/") else { return defaultBottles }
        return URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
    }

    static func configuredBottleRoot() -> URL {
        let path = CFPreferencesCopyAppValue("BottleDir" as CFString, crossOverID as CFString) as? String
        return bottleRoot(configuredPath: path)
    }

    static func validURL(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 32_768 &&
        !value.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) &&
        URL(string: value)?.scheme?.lowercased() == "nxl"
    }

    static func validBottle(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.hasPrefix("-") &&
        !name.contains("/") && !name.contains("\\") &&
        !name.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 })
    }

    static func wineURL() -> URL? {
        let fm = FileManager.default
        let candidates = [NSWorkspace.shared.urlForApplication(withBundleIdentifier: crossOverID),
                          URL(fileURLWithPath: "/Applications/CrossOver.app"),
                          fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications/CrossOver.app")]
        return candidates.compactMap { $0?.appendingPathComponent("Contents/SharedSupport/CrossOver/bin/wine") }
            .first { fm.isExecutableFile(atPath: $0.path) }
    }

    static func nexonBottle(named name: String, in root: URL) -> NexonBottle? {
        guard validBottle(name) else { return nil }
        let directory = root.appendingPathComponent(name, isDirectory: true)
        for programFiles in ["Program Files (x86)", "Program Files"] {
            let bottle = NexonBottle(directory: directory, programFiles: programFiles)
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: bottle.executable.path, isDirectory: &isDirectory),
               !isDirectory.boolValue {
                return bottle
            }
        }
        return nil
    }

    static func availableBottles(in root: URL) -> [NexonBottle] {
        ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [])
            .sorted().compactMap { nexonBottle(named: $0, in: root) }
    }

    static func preferredBottle(from bottles: [NexonBottle], savedPath: String?, legacyName: String?,
                                url: String, forcePicker: Bool) -> NexonBottle? {
        guard !forcePicker else { return nil }
        // A missing recorded bottle may be on an unplugged disk. Ask before changing it.
        if let savedPath { return bottles.first { $0.directory.path == savedPath } }
        if let legacyName {
            return bottles.first { $0.name == legacyName && $0.root.path == defaultBottles.path }
        }
        guard isTaiwanGameURL(url) else { return nil }
        let gameBottles = bottles.filter(\.hasTaiwanGame)
        return gameBottles.count == 1 ? gameBottles.first : nil
    }

    static func isTaiwanGameURL(_ value: String) -> Bool {
        guard let url = URL(string: value) else { return false }
        return url.scheme?.lowercased() == "nxl" && url.host?.lowercased() == "play" && url.path == "/59826"
    }

    static func arguments(bottle: NexonBottle, url: String, diagnoseSync: Bool = false) -> [String] {
        // CrossOver uses the bottle name again when exporting macOS shortcuts.
        let debug = diagnoseSync && url == gameURL ? "-all,err+sync" : "-all"
        return ["--bottle", bottle.name, "--scope", "private", "--no-wait", "--debugmsg", debug, "--workdir",
                bottle.clientDirectory.path, bottle.executable.path] + flags +
               ["--nxl=" + url, bottle.windowsFrontEnd]
    }

    static var focusHelper: URL? { Bundle.main.url(forResource: "MabinogiFocus", withExtension: "exe") }

    static func startFocusRecovery(wine: URL, bottle: NexonBottle) {
        guard !CommandLine.arguments.contains("--no-focus-recovery"), let helper = focusHelper else { return }
        let task = Process()
        task.executableURL = wine
        task.arguments = ["--bottle", bottle.name, "--scope", "private", "--no-gui",
                          "--no-wait", "--debugmsg", "-all", helper.path]
        task.environment = environment(bottle: bottle, inherited: ProcessInfo.processInfo.environment)
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        // The helper follows the Windows game process and exits with it.
        // A missing or incompatible helper must not interrupt the game.
        do { try task.run() } catch { NSLog("無法啟動遊戲鍵盤焦點修復程式") }
    }

    static func configureGraphics(wine: URL, bottle: NexonBottle, url: String) throws {
        guard isTaiwanGameURL(url), BottleGraphics.supportsDXMT(wine: wine) else { return }
        try BottleGraphics.applyDXMT(to: bottle)
    }

    static func configureWebView(bottle: NexonBottle, url: String) throws {
        guard isTaiwanGameURL(url), bottle.hasTaiwanGame else { return }
        let helper = bottle.taiwanToyWebViewHelper
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: helper.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else { return }
        try BottleWebView.apply(to: bottle)
    }

    static func configureBootConfig(bottle: NexonBottle, url: String) throws {
        guard isTaiwanGameURL(url), bottle.hasTaiwanGame else { return }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: bottle.taiwanBootConfig.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else { return }
        try BottleBootConfig.apply(to: bottle)
    }

    static func configureMediaFoundation(bottle: NexonBottle, url: String) throws {
        guard isTaiwanGameURL(url) else { return }
        try BottleMediaFoundation.apply(to: bottle)
    }

    static func configureProcessMemory(bottle: NexonBottle, url: String) throws {
        guard isTaiwanGameURL(url) else { return }
        try BottleProcessMemory.apply(to: bottle)
    }

    static func environment(bottle: NexonBottle, inherited: [String: String], taiwanVideoFix: Bool = false) -> [String: String] {
        var environment = inherited
        environment["CX_BOTTLE_PATH"] = bottle.root.path
        environment.removeValue(forKey: "CX_INITIALIZED")
        if taiwanVideoFix {
            environment["WINEDLLOVERRIDES"] =
                BottleMediaFoundation.mergingOverrides(environment["WINEDLLOVERRIDES"])
        }
        return environment
    }

    private static func tcpBuffer(_ key: String) -> Int? {
        var value: UInt32 = 0
        var bytes = MemoryLayout.size(ofValue: value)
        guard sysctlbyname(key, &value, &bytes, nil, 0) == 0, bytes == MemoryLayout.size(ofValue: value) else { return nil }
        return Int(value)
    }

    static func tcpBuffersSufficient() -> Bool {
        (tcpBuffer("net.inet.tcp.sendspace") ?? 0) >= 1_000_000 &&
        (tcpBuffer("net.inet.tcp.recvspace") ?? 0) >= 1_000_000
    }

    static func appleScriptLiteral(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    static func networkInstallScript(_ script: URL) -> String {
        "do shell script \"/bin/bash \" & quoted form of \(appleScriptLiteral(script.path)) & \" install\" with administrator privileges"
    }
}

enum HTTPDownload {
    enum Failure: LocalizedError {
        case failed
        var errorDescription: String? { "下載失敗，請確認網路連線後再試一次。" }
    }

    /// Downloads to a private temporary file. URLSession downloads carry no quarantine attribute.
    static func file(_ url: URL, maximumBytes: Int, timeout: TimeInterval) throws -> URL {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.httpAdditionalHeaders = ["User-Agent": "MabinogiMobileMac"]
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let done = DispatchSemaphore(value: 0)
        var result: Result<URL, Error> = .failure(Failure.failed)
        session.downloadTask(with: url) { location, response, error in
            defer { done.signal() }
            guard error == nil, let location, (response as? HTTPURLResponse)?.statusCode == 200,
                  let size = (try? location.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
                  (1...maximumBytes).contains(size) else { return }
            let kept = FileManager.default.temporaryDirectory
                .appendingPathComponent("mabinogi-\(UUID().uuidString)-\(url.lastPathComponent)")
            result = Result { try FileManager.default.moveItem(at: location, to: kept); return kept }
        }.resume()
        done.wait()
        return try result.get()
    }

    static func run(_ tool: String, _ arguments: [String]) -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: tool)
        task.arguments = arguments
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return false }
        task.waitUntilExit()
        return task.terminationStatus == 0
    }
}

enum AppRelease {
    static let repository = "kimi7011/mabinogi-mobile-macos"
    static let appName = "瑪奇 Mobile 啟動.app"
    static let diskImageName = "MabinogiMobileMac.dmg"
    static let checksumName = "SHA256SUMS.txt"
    static let latestAPI = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    static let latestPage = URL(string: "https://github.com/\(repository)/releases/latest")!
    private static let downloadPrefix = "https://github.com/\(repository)/releases/download/"

    struct Release: Equatable {
        let version: String
        let notes: String
        let diskImage: URL
        let checksums: URL
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    static func versionComponents(_ value: String) -> [Int]? {
        let trimmed = value.hasPrefix("v") ? String(value.dropFirst()) : value
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(parts.count), parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCII) }) else { return nil }
        let numbers = parts.compactMap { Int($0) }
        return numbers.count == parts.count ? numbers : nil
    }

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        guard let new = versionComponents(candidate), let old = versionComponents(current) else { return false }
        for index in 0..<max(new.count, old.count) {
            let lhs = index < new.count ? new[index] : 0, rhs = index < old.count ? old[index] : 0
            if lhs != rhs { return lhs > rhs }
        }
        return false
    }

    static func parse(_ data: Data) -> Release? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["draft"] as? Bool != true, json["prerelease"] as? Bool != true,
              let tag = json["tag_name"] as? String, versionComponents(tag) != nil,
              let assets = json["assets"] as? [[String: Any]] else { return nil }
        func asset(_ name: String) -> URL? {
            guard let link = assets.first(where: { $0["name"] as? String == name })?["browser_download_url"] as? String,
                  link.hasPrefix(downloadPrefix), link.hasSuffix("/" + name) else { return nil }
            return URL(string: link)
        }
        guard let diskImage = asset(diskImageName), let checksums = asset(checksumName) else { return nil }
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        return Release(version: version, notes: json["body"] as? String ?? "", diskImage: diskImage, checksums: checksums)
    }

    /// Release notes are GitHub Markdown; the update dialog shows them as readable plain text.
    static func plainNotes(_ markdown: String) -> String {
        let link = try! NSRegularExpression(pattern: #"\[([^\]]+)\]\([^)]+\)"#)
        var lines: [String] = []
        for raw in markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            var line = raw.trimmingCharacters(in: .whitespaces)
            while line.hasPrefix("#") { line.removeFirst() }
            line = line.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("- ") || line.hasPrefix("* ") { line = "• " + line.dropFirst(2) }
            line = link.stringByReplacingMatches(in: line, range: NSRange(line.startIndex..., in: line), withTemplate: "$1")
            line = line.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
            if line.isEmpty, lines.last?.isEmpty ?? true { continue }
            lines.append(line)
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    static func expectedDigest(in checksums: String, for name: String) -> String? {
        for line in checksums.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: " ", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard fields.count == 2 else { continue }
            let file = fields[1].hasPrefix("*") ? String(fields[1].dropFirst()) : fields[1]
            if file == name, fields[0].count == 64, fields[0].allSatisfy(\.isHexDigit) { return fields[0].lowercased() }
        }
        return nil
    }

    static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func latest(completion: @escaping (Release?) -> Void) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 3
        let session = URLSession(configuration: configuration)
        var request = URLRequest(url: latestAPI)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("MabinogiMobileMac", forHTTPHeaderField: "User-Agent")
        session.dataTask(with: request) { data, response, _ in
            guard (response as? HTTPURLResponse)?.statusCode == 200, let data, data.count <= 1 << 20 else {
                completion(nil)
                return
            }
            completion(parse(data))
        }.resume()
        session.finishTasksAndInvalidate()
    }
}

enum AppUpdateInstaller {
    enum Failure: LocalizedError {
        case notWritable, checksum, image, swap
        var errorDescription: String? {
            switch self {
            case .notWritable: return "目前 App 所在的資料夾無法寫入。"
            case .checksum: return "下載的安裝檔與 GitHub 公布的 SHA-256 不符，已停止更新。"
            case .image: return "新版安裝檔無法開啟或驗證失敗。"
            case .swap: return "無法替換目前的 App，已保留原本版本。"
            }
        }
    }

    static let stagingPrefix = ".mabinogi-update."

    static func isReleaseApp(_ app: URL, version: String) -> Bool {
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
              info["CFBundleShortVersionString"] as? String == version else { return false }
        return HTTPDownload.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
    }

    /// Replaces `bundle` with the verified release; the previous App stays in a staging folder until next launch.
    static func install(_ release: AppRelease.Release, over bundle: URL) throws {
        let fm = FileManager.default
        let parent = bundle.deletingLastPathComponent()
        guard fm.isWritableFile(atPath: parent.path), fm.isWritableFile(atPath: bundle.path) else { throw Failure.notWritable }
        let checksumFile = try HTTPDownload.file(release.checksums, maximumBytes: 65_536, timeout: 20)
        defer { try? fm.removeItem(at: checksumFile) }
        guard let expected = AppRelease.expectedDigest(
            in: String(decoding: try Data(contentsOf: checksumFile), as: UTF8.self), for: AppRelease.diskImageName) else {
            throw Failure.checksum
        }
        let image = try HTTPDownload.file(release.diskImage, maximumBytes: 200 << 20, timeout: 60)
        defer { try? fm.removeItem(at: image) }
        guard try AppRelease.sha256(of: image) == expected else { throw Failure.checksum }

        let staging = parent.appendingPathComponent(stagingPrefix + UUID().uuidString, isDirectory: true)
        let mount = fm.temporaryDirectory.appendingPathComponent("mabinogi-mount-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        try fm.createDirectory(at: mount, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: mount) }
        guard HTTPDownload.run("/usr/bin/hdiutil",
                               ["attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path, image.path]) else {
            try? fm.removeItem(at: staging)
            throw Failure.image
        }
        let source = mount.appendingPathComponent(AppRelease.appName)
        let staged = staging.appendingPathComponent(bundle.lastPathComponent)
        let copied = isReleaseApp(source, version: release.version) &&
            HTTPDownload.run("/usr/bin/ditto", [source.path, staged.path])
        _ = HTTPDownload.run("/usr/bin/hdiutil", ["detach", mount.path, "-force"])
        guard copied, isReleaseApp(staged, version: release.version) else {
            try? fm.removeItem(at: staging)
            throw Failure.image
        }
        DispatchQueue.main.sync { _ = OfficialIcon.applyCached(to: staged) }
        let previous = staging.appendingPathComponent("previous.app")
        do { try fm.moveItem(at: bundle, to: previous) } catch { throw Failure.swap }
        do { try fm.moveItem(at: staged, to: bundle) } catch {
            try? fm.moveItem(at: previous, to: bundle)
            throw Failure.swap
        }
        // An interrupted swap may leave the only working copy in staging.
        // Mark only a completed swap, and only for this installation.
        try? Data(bundle.lastPathComponent.utf8).write(to: staging.appendingPathComponent(".installed"), options: .atomic)
    }

    static func removeLeftovers(beside bundle: URL) {
        let fm = FileManager.default
        let parent = bundle.deletingLastPathComponent()
        let items = (try? fm.contentsOfDirectory(atPath: parent.path)) ?? []
        for name in items where name.hasPrefix(stagingPrefix) {
            let stage = parent.appendingPathComponent(name)
            let previous = stage.appendingPathComponent("previous.app")
            let marker = stage.appendingPathComponent(".installed")
            guard UUID(uuidString: String(name.dropFirst(stagingPrefix.count))) != nil,
                  (try? stage.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
                  let entries = try? fm.contentsOfDirectory(atPath: stage.path),
                  (try? previous.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
                  AppLocation.isOwnApp(previous) else { continue }
            if entries == ["previous.app"] {
                // v0.1.37 and earlier didn't write a marker. Only a verified
                // newer installation at the normal path supersedes that copy.
                func version(_ app: URL) -> String? {
                    NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
                }
                guard bundle.lastPathComponent == AppRelease.appName, AppLocation.isOwnApp(bundle),
                      let old = version(previous), let installed = version(bundle),
                      AppRelease.isNewer(installed, than: old) else { continue }
            } else {
                let expected = Data(bundle.lastPathComponent.utf8)
                guard Set(entries) == ["previous.app", ".installed"],
                      let attributes = try? marker.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                      attributes.isRegularFile == true, attributes.fileSize == expected.count,
                      (try? Data(contentsOf: marker)) == expected else { continue }
            }
            // Never recursively remove the staging directory or new siblings.
            do {
                try fm.removeItem(at: previous)
                if entries.contains(".installed") { try fm.removeItem(at: marker) }
                _ = rmdir(stage.path)
            } catch { continue }
        }
    }
}

enum AppLocation {
    static let userApplications = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Applications", isDirectory: true)

    /// Opened straight from the DMG or from a Gatekeeper App Translocation mirror.
    static func isTemporary(_ bundle: URL) -> Bool {
        if bundle.path.contains("/AppTranslocation/") { return true }
        return (try? bundle.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true
    }

    static func isOwnApp(_ app: URL) -> Bool {
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleIdentifier"] as? String ==
            Bundle.main.bundleIdentifier
    }

    static func install(from bundle: URL) throws -> URL {
        let fm = FileManager.default
        let system = URL(fileURLWithPath: "/Applications", isDirectory: true)
        let directory = fm.isWritableFile(atPath: system.path) ? system : userApplications
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let target = directory.appendingPathComponent(AppRelease.appName)
        if fm.fileExists(atPath: target.path) {
            guard isOwnApp(target) else { throw CocoaError(.fileWriteFileExists) }
            try fm.trashItem(at: target, resultingItemURL: nil)
        }
        guard HTTPDownload.run("/usr/bin/ditto", [bundle.path, target.path]) else { throw CocoaError(.fileWriteUnknown) }
        // The user already approved this copy in Gatekeeper; the installed copy must not be translocated again.
        _ = HTTPDownload.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", target.path])
        return target
    }

    /// ZIP and Homebrew releases installed into ~/Applications; keep a single launcher once the DMG copy runs.
    static func retireUserCopy(current bundle: URL) {
        let old = userApplications.appendingPathComponent(AppRelease.appName)
        guard bundle.path.hasPrefix("/Applications/"), old.standardizedFileURL != bundle.standardizedFileURL,
              FileManager.default.fileExists(atPath: old.path), isOwnApp(old) else { return }
        _ = HTTPDownload.run(
            "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister",
            ["-u", old.path])
        try? FileManager.default.trashItem(at: old, resultingItemURL: nil)
    }
}

enum OfficialIcon {
    static let lookup = URL(string: "https://itunes.apple.com/lookup?id=6759030432&country=tw")!
    private static let artworkPattern = try! NSRegularExpression(
        pattern: #"^https://is[0-9]+-ssl\.mzstatic\.com/image/thumb/([A-Za-z0-9_-][A-Za-z0-9_.-]*/)+[0-9]{2,4}x[0-9]{2,4}bb\.(jpg|jpeg|png|webp)$"#)

    static var cache: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MabinogiMobileMac/MabinogiOfficial.icns")
    }

    static func hasIcon(_ bundle: URL) -> Bool {
        NSDictionary(contentsOf: bundle.appendingPathComponent("Contents/Info.plist"))?["CFBundleIconFile"] != nil ||
            FileManager.default.fileExists(atPath: bundle.appendingPathComponent("Icon\r").path)
    }

    @discardableResult
    static func applyCached(to bundle: URL) -> Bool {
        if hasIcon(bundle) { return true }
        guard let image = NSImage(contentsOf: cache) else { return false }
        return NSWorkspace.shared.setIcon(image, forFile: bundle.path, options: [])
    }

    static func artworkURL(from data: Data) -> URL? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = (json["results"] as? [[String: Any]])?.first,
              result["trackId"] as? Int == 6759030432, result["bundleId"] as? String == "com.nexon.devcat.mm.tw",
              let artwork = result["artworkUrl512"] as? String,
              artworkPattern.firstMatch(in: artwork, range: NSRange(artwork.startIndex..., in: artwork)) != nil else {
            return nil
        }
        return URL(string: artwork)
    }

    /// The App Store artwork is fetched on the user's Mac instead of being redistributed in the DMG.
    static func ensure(for bundle: URL) {
        guard !hasIcon(bundle) else { return }
        DispatchQueue.global(qos: .utility).async {
            if !FileManager.default.fileExists(atPath: cache.path) { try? download() }
            DispatchQueue.main.async { applyCached(to: bundle) }
        }
    }

    private static func download() throws {
        let fm = FileManager.default
        let lookupFile = try HTTPDownload.file(lookup, maximumBytes: 1 << 20, timeout: 15)
        defer { try? fm.removeItem(at: lookupFile) }
        guard let artwork = artworkURL(from: try Data(contentsOf: lookupFile)) else { throw HTTPDownload.Failure.failed }
        let large = artwork.deletingLastPathComponent().appendingPathComponent("1024x1024bb.png")
        let work = fm.temporaryDirectory.appendingPathComponent("mabinogi-icon-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: work) }
        var lastError: Error = HTTPDownload.Failure.failed
        for source in [large, artwork] {
            do {
                let image = try HTTPDownload.file(source, maximumBytes: 4 << 20, timeout: 20)
                defer { try? fm.removeItem(at: image) }
                let iconset = work.appendingPathComponent(UUID().uuidString + ".iconset", isDirectory: true)
                try AppIcon.makeIconset(from: image, at: iconset)
                try fm.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
                let output = work.appendingPathComponent("MabinogiOfficial.icns")
                guard HTTPDownload.run("/usr/bin/iconutil", ["-c", "icns", "-o", output.path, iconset.path]) else {
                    throw AppIcon.RenderError.cannotRender
                }
                try? fm.removeItem(at: cache)
                try fm.moveItem(at: output, to: cache)
                return
            } catch { lastError = error }
        }
        throw lastError
    }
}

final class NexonBridge: NSObject, NSApplicationDelegate {
    private var activeGameWine: (bottle: URL, wine: URL)?
    private var receivedURL = false
    private var handledLaunch = false
    private var pendingHandler: UUID?
    private var jobs: [UUID: Process] = [:]
    private var clipRepairs: Set<URL> = []
    private var gameExitMonitor: GameExitMonitor?
    private var startupRecovery: NexonStartupRecovery?
    private var playRequest: UUID?
    private var legacyRestart: UUID?
    private weak var legacyRestartAlertWindow: NSWindow?
    private weak var bottlePickerButton: NSButton?

    @objc private func bottleSelectionChanged(_ sender: NSPopUpButton) {
        bottlePickerButton?.isEnabled = sender.indexOfSelectedItem > 0
    }

    func applicationWillTerminate(_ notification: Notification) {
        gameExitMonitor?.stop()
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(openURL(_:reply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let bundle = Bundle.main.bundleURL
        // An isolated test launch must not enumerate its parent folder,
        // clean up a different installation or update the app icon.
        if !CommandLine.arguments.contains("--keep-handler"), !AppLocation.isTemporary(bundle) {
            AppUpdateInstaller.removeLeftovers(beside: bundle)
            AppLocation.retireUserCopy(current: bundle)
            OfficialIcon.ensure(for: bundle)
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.receivedURL else { return }
            guard !self.moveIntoApplicationsIfNeeded() else { return }
            self.checkForUpdate {
                if !self.receivedURL { self.launch(Launcher.gameURL) }
            }
        }
    }

    /// Returns true when this copy hands over to the installed one and quits.
    private func moveIntoApplicationsIfNeeded() -> Bool {
        let bundle = Bundle.main.bundleURL
        guard AppLocation.isTemporary(bundle), !CommandLine.arguments.contains("--keep-handler") else { return false }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "把「瑪奇 Mobile 啟動」安裝到應用程式資料夾"
        alert.informativeText = "目前是直接從安裝映像檔（DMG）開啟。安裝到「應用程式」後才能保存設定並自動更新。若已有舊版，會先移到垃圾桶。"
        alert.addButton(withTitle: "安裝並開啟")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { NSApp.terminate(nil); return true }
        do {
            let installed = try AppLocation.install(from: bundle)
            relaunch(installed)
        } catch {
            fail("無法安裝到應用程式資料夾", "請把 DMG 視窗裡的「瑪奇 Mobile 啟動」拖到「應用程式」資料夾，再從那裡開啟。\n\n\(error.localizedDescription)")
        }
        return true
    }

    private func relaunch(_ app: URL) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: app, configuration: configuration) { _, error in
            DispatchQueue.main.async {
                if error != nil { NSWorkspace.shared.activateFileViewerSelecting([app]) }
                NSApp.terminate(nil)
            }
        }
    }

    private func checkForUpdate(_ proceed: @escaping () -> Void) {
        let defaults = UserDefaults.standard
        let bundle = Bundle.main.bundleURL
        if CommandLine.arguments.contains("--keep-handler") || CommandLine.arguments.contains("--no-update-check") ||
            AppLocation.isTemporary(bundle) {
            proceed()
            return
        }
        if let last = defaults.object(forKey: "LastUpdateCheck") as? Date, Date().timeIntervalSince(last) < 3600 {
            proceed()
            return
        }
        AppRelease.latest { release in
            DispatchQueue.main.async {
                guard !self.receivedURL else { return }
                if release != nil { defaults.set(Date(), forKey: "LastUpdateCheck") }
                guard let release, AppRelease.isNewer(release.version, than: AppRelease.currentVersion),
                      defaults.string(forKey: "SkippedUpdateVersion") != release.version else {
                    proceed()
                    return
                }
                self.offerUpdate(release, proceed: proceed)
            }
        }
    }

    private func offerUpdate(_ release: AppRelease.Release, proceed: @escaping () -> Void) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "有新版本 \(release.version)（目前 \(AppRelease.currentVersion)）"
        alert.informativeText = "請看完下方的更新內容再決定是否更新。更新會下載並驗證 GitHub 上的新版，完成後自動重新開啟；CrossOver 容器、登入與設定都會保留。"
        let notes = AppRelease.plainNotes(release.notes)
        if !notes.isEmpty {
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 460, height: 260))
            scroll.hasVerticalScroller = true
            scroll.borderType = .bezelBorder
            let text = NSTextView(frame: scroll.bounds)
            text.isEditable = false
            text.isRichText = false
            text.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
            text.textContainerInset = NSSize(width: 6, height: 6)
            text.autoresizingMask = [.width]
            text.textContainer?.widthTracksTextView = true
            text.string = notes
            scroll.documentView = text
            alert.accessoryView = scroll
        }
        alert.addButton(withTitle: "立即更新")
        alert.addButton(withTitle: "稍後")
        alert.addButton(withTitle: "略過此版本")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            installUpdate(release, proceed: proceed)
        case .alertThirdButtonReturn:
            UserDefaults.standard.set(release.version, forKey: "SkippedUpdateVersion")
            proceed()
        default:
            proceed()
        }
    }

    private func installUpdate(_ release: AppRelease.Release, proceed: @escaping () -> Void) {
        let bundle = Bundle.main.bundleURL
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 90), styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = "瑪奇 Mobile 啟動"
        let label = NSTextField(labelWithString: "正在下載並驗證 \(release.version)…")
        label.frame = NSRect(x: 20, y: 50, width: 320, height: 20)
        let indicator = NSProgressIndicator(frame: NSRect(x: 20, y: 20, width: 320, height: 20))
        indicator.style = .bar
        indicator.isIndeterminate = true
        indicator.startAnimation(nil)
        panel.contentView?.addSubview(label)
        panel.contentView?.addSubview(indicator)
        panel.center()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try AppUpdateInstaller.install(release, over: bundle) }
            DispatchQueue.main.async {
                panel.orderOut(nil)
                switch result {
                case .success:
                    self.relaunch(bundle)
                case .failure(let error):
                    let alert = NSAlert()
                    alert.messageText = "無法自動更新"
                    alert.informativeText = "\(error.localizedDescription)\n\n可以先用目前版本繼續遊玩，或到 GitHub 手動下載新版 DMG。"
                    alert.addButton(withTitle: "繼續遊玩")
                    alert.addButton(withTitle: "開啟下載頁面")
                    if alert.runModal() == .alertSecondButtonReturn { NSWorkspace.shared.open(AppRelease.latestPage) }
                    proceed()
                }
            }
        }
    }

    private func installNetworkSettings() -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "套用網路相容設定"
        alert.informativeText = "第一次使用需要調大 macOS 的 TCP 收送緩衝區，改善 Nexon 下載驗證與其他玩家同步，並在開機時自動維持。\n\n下一步 macOS 會要求一次管理員密碼；密碼由系統處理，此工具不會看到或保存。"
        alert.addButton(withTitle: "繼續")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { NSApp.terminate(nil); return false }
        guard let script = Bundle.main.url(forResource: "network-settings", withExtension: "sh") else {
            fail("安裝檔不完整", "App 內缺少網路設定腳本，請重新下載最新版 DMG。")
            return false
        }
        var error: NSDictionary?
        NSAppleScript(source: Launcher.networkInstallScript(script))?.executeAndReturnError(&error)
        if let error {
            if error[NSAppleScript.errorNumber] as? Int == -128 { NSApp.terminate(nil); return false }
            fail("無法套用網路相容設定", "\(error[NSAppleScript.errorMessage] as? String ?? "")\n\n請重新開啟「瑪奇 Mobile 啟動」再試一次。")
            return false
        }
        guard Launcher.tcpBuffersSufficient() else {
            fail("網路相容設定未生效", "macOS 未回報新的 TCP 緩衝區數值。請重新開機後再開啟「瑪奇 Mobile 啟動」。")
            return false
        }
        return true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard handledLaunch, !flag, jobs.isEmpty else { return true }
        launch(Launcher.gameURL)
        return false
    }

    @objc private func openURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        receivedURL = true
        guard let value = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
              Launcher.validURL(value) else {
            fail("無法開啟此連結", "請從瑪奇 Mobile 台灣官方網站重新啟動或登入。")
            return
        }
        launch(value)
    }

    private func fail(_ title: String, _ message: String, action: (title: String, url: URL)? = nil) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: action?.title ?? "好")
        if action != nil { alert.addButton(withTitle: "關閉") }
        if alert.runModal() == .alertFirstButtonReturn, let action { NSWorkspace.shared.open(action.url) }
        NSApp.terminate(nil)
    }

    private func selectedBottle(from bottles: [NexonBottle], url: String) -> NexonBottle? {
        let defaults = UserDefaults.standard
        let savedPath = defaults.string(forKey: "BottlePath")
        if let preferred = Launcher.preferredBottle(from: bottles, savedPath: savedPath,
                                                    legacyName: defaults.string(forKey: "BottleName"), url: url,
                                                    forcePicker: CommandLine.arguments.contains("--choose-bottle")) {
            if preferred.directory.path != savedPath { defaults.set(preferred.directory.path, forKey: "BottlePath") }
            return preferred
        }
        let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 300, height: 26))
        picker.addItems(withTitles: ["請選擇容器…"] + bottles.map(\.name))
        picker.menu?.items.first?.isEnabled = false
        picker.target = self
        picker.action = #selector(bottleSelectionChanged(_:))
        let alert = NSAlert()
        alert.messageText = "選擇 Nexon Launcher 所在的 CrossOver 容器"
        alert.informativeText = "請選擇用於瑪奇 Mobile、已安裝台灣版 Nexon Launcher 的容器。往後的啟動、圖形設定與登入回傳都會使用此容器。"
        alert.accessoryView = picker
        let useButton = alert.addButton(withTitle: "使用此容器")
        useButton.isEnabled = false
        bottlePickerButton = useButton
        alert.addButton(withTitle: "取消")
        NSApp.activate(ignoringOtherApps: true)
        defer { bottlePickerButton = nil }
        guard alert.runModal() == .alertFirstButtonReturn,
              let name = picker.titleOfSelectedItem,
              let bottle = bottles.first(where: { $0.name == name }) else { return nil }
        defaults.set(bottle.directory.path, forKey: "BottlePath")
        return bottle
    }

    private func prepareHandler(_ completion: @escaping () -> Void) {
        pendingHandler = nil
        // An isolated integration harness can deliver the URL to this App
        // explicitly, without replacing another installed Nexon handler.
        if CommandLine.arguments.contains("--keep-handler") {
            completion()
            return
        }
        let current = NSWorkspace.shared.urlForApplication(toOpen: URL(string: Launcher.gameURL)!)
        // Gatekeeper may run a downloaded App from an AppTranslocation path.
        // All copies of this tool share the selected bottle in UserDefaults, so
        // an installed handler with our bundle ID already routes to that bottle.
        let ownID = Bundle.main.bundleIdentifier
        let handledByThisTool = ownID != nil && current.flatMap { Bundle(url: $0)?.bundleIdentifier } == ownID
        if current?.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL || handledByThisTool {
            completion()
            return
        }
        let alert = NSAlert()
        alert.messageText = "設定 Nexon 登入回傳"
        alert.informativeText = "將 nxl:// 連結交給此工具，讓 Facebook／Nexon 登入後回到剛才選定的容器。這也會影響其他 Nexon 遊戲的啟動連結；移除工具時可還原原本的處理程式。"
        alert.addButton(withTitle: "設定並繼續")
        alert.addButton(withTitle: "取消")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { NSApp.terminate(nil); return }
        let request = UUID()
        pendingHandler = request
        NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: "nxl") { error in
            DispatchQueue.main.async {
                guard self.pendingHandler == request else { return }
                self.pendingHandler = nil
                guard error == nil else {
                    self.fail("無法設定登入回傳", "macOS 未允許此工具接收 Nexon 連結。請重新開啟工具，再依系統提示選擇處理程式。")
                    return
                }
                if let current, UserDefaults.standard.string(forKey: "PreviousNXLHandlerPath") == nil {
                    UserDefaults.standard.set(current.path, forKey: "PreviousNXLHandlerPath")
                }
                completion()
            }
        }
    }

    private func launch(_ url: String) {
        let playingTaiwan = Launcher.isTaiwanGameURL(url)
        // Coalesce repeated clicks during bootstrap. An actual login callback
        // takes precedence over a pending shutdown or retry.
        if url == Launcher.gameURL, startupRecovery != nil { return }
        cancelStartupRecovery()
        if let window = legacyRestartAlertWindow {
            if playingTaiwan { return }
            // Let a login link proceed after dismissing our modal prompt.
            legacyRestart = nil
            if NSApp.modalWindow === window { NSApp.abortModal() }
            DispatchQueue.main.async { [weak self] in self?.launch(url) }
            return
        }
        if legacyRestart != nil {
            if playingTaiwan { return }
            legacyRestart = nil
        }
        handledLaunch = true
        if playingTaiwan {
            // Follow the newly requested game with a fresh monitor.
            gameExitMonitor?.stop()
            gameExitMonitor = nil
            activeGameWine = nil
        }
        guard let wine = Launcher.wineURL() else {
            fail("找不到 CrossOver", "請從 CodeWeavers 官網下載並安裝 CrossOver。完成 CrossOver 的首次設定後，再開啟「瑪奇 Mobile 啟動」。",
                 action: ("開啟 CrossOver 官方下載", Launcher.crossOverDownloadURL))
            return
        }
        guard Launcher.tcpBuffersSufficient() || installNetworkSettings() else { return }
        let root = Launcher.configuredBottleRoot()
        guard !root.path.contains(":") else {
            fail("CrossOver 容器資料夾的路徑含有冒號", "CrossOver 的命令列會把冒號視為資料夾分隔符號。請在 CrossOver 的「系統整合」設定中選擇路徑沒有冒號的容器資料夾。")
            return
        }
        if !CommandLine.arguments.contains("--choose-bottle"),
           let path = UserDefaults.standard.string(forKey: "BottlePath"),
           let saved = Launcher.nexonBottle(named: (path as NSString).lastPathComponent, in: root),
           saved.directory.path == path {
            prepareHandler { self.startClient(wine: wine, bottle: saved, url: url) }
            return
        }
        let bottles = Launcher.availableBottles(in: root)
        guard !bottles.isEmpty else {
            fail("找不到已安裝的 Nexon Launcher",
                 "請下載台灣版 Nexon Launcher。在 CrossOver 選擇「安裝未列出的應用程式」，選取 NexonLauncherSetup_TW.exe，建立 Windows 10 64 位元容器。等 Nexon Launcher 完成首次更新後關閉它，再開啟「瑪奇 Mobile 啟動」。\n\n若已安裝在外接磁碟，請先接上磁碟並確認容器資料夾可存取。\n\(root.path)",
                 action: ("下載官方 Nexon Launcher", Launcher.nexonDownloadURL))
            return
        }
        guard let bottle = selectedBottle(from: bottles, url: url) else {
            NSApp.terminate(nil)
            return
        }
        prepareHandler { self.startClient(wine: wine, bottle: bottle, url: url) }
    }

    private func startClient(wine: URL, bottle: NexonBottle, url: String) {
        guard legacyRestart == nil else { return }
        if Launcher.isTaiwanGameURL(url), jobs.isEmpty, GameExitProcesses.hasApplicationCandidate(bottle.executable) {
            let runtime = ZhuyinRuntime.installation(for: wine, useInput: !CommandLine.arguments.contains("--no-zhuyin"))
            let cachedWine = runtime.flatMap { $0.ready() ? $0.wine : nil }
            let processes = GameExitProcesses(bottle: bottle, wine: wine, alternateWine: cachedWine)
            if let old = processes.legacyLauncher() {
                offerLegacyRestart(old, processes: processes, wine: wine, bottle: bottle, url: url)
                return
            }
        }
        runClient(wine: wine, bottle: bottle, url: url)
    }

    private func offerLegacyRestart(_ old: WatchedProcess, processes: GameExitProcesses,
                                    wine: URL, bottle: NexonBottle, url: String) {
        let token = UUID()
        legacyRestart = token
        let alert = NSAlert()
        alert.messageText = "Nexon Launcher 需要重新開啟"
        alert.informativeText = "這個容器的 Nexon Launcher 仍由 CrossOver 原本的入口開啟。如果仍在下載或更新，請選擇「稍後」。確認更新完成後，啟動器會正常關閉舊視窗，再用瑪奇 Mobile 的相容設定重新開啟。"
        alert.addButton(withTitle: "稍後")
        alert.addButton(withTitle: "更新已完成，重新開啟")
        let response = runLegacyRestartAlert(alert)
        guard legacyRestart == token else { return }
        guard response == .alertSecondButtonReturn else {
            legacyRestart = nil
            terminateIfIdle()
            return
        }

        if !processes.hasExited(old), !processes.requestLegacyQuit(old), !processes.hasExited(old) {
            legacyRestartFailed()
            return
        }
        waitForLegacyQuit(old, processes: processes, wine: wine, bottle: bottle, url: url,
                          token: token, deadline: .now() + 10)
    }

    private func waitForLegacyQuit(_ old: WatchedProcess, processes: GameExitProcesses, wine: URL,
                                   bottle: NexonBottle, url: String, token: UUID, deadline: DispatchTime) {
        guard legacyRestart == token else { return }
        if processes.hasExited(old), processes.canRelaunchAfterLegacyQuit(old) {
            legacyRestart = nil
            runClient(wine: wine, bottle: bottle, url: url)
            return
        }
        guard DispatchTime.now() < deadline else {
            legacyRestartFailed()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.waitForLegacyQuit(old, processes: processes, wine: wine, bottle: bottle, url: url,
                                    token: token, deadline: deadline)
        }
    }

    private func legacyRestartFailed() {
        let token = legacyRestart
        let alert = NSAlert()
        alert.messageText = "無法確認 Nexon Launcher 可以重新開啟"
        alert.informativeText = "如果 Nexon Launcher 仍開著，請等下載或更新完成。確認該容器專供瑪奇 Mobile、遊戲已關閉後，在 CrossOver 選取該容器，按「結束所有應用程式」（Quit All Applications），再開啟「瑪奇 Mobile 啟動」。"
        alert.addButton(withTitle: "好")
        _ = runLegacyRestartAlert(alert)
        guard legacyRestart == token else { return }
        legacyRestart = nil
        terminateIfIdle()
    }

    private func runLegacyRestartAlert(_ alert: NSAlert) -> NSApplication.ModalResponse {
        legacyRestartAlertWindow = alert.window
        defer {
            legacyRestartAlertWindow = nil
            alert.window.orderOut(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal()
    }

    private func runClient(wine: URL, bottle: NexonBottle, url: String, mayRestart: Bool = true) {
        do {
            try Launcher.configureGraphics(wine: wine, bottle: bottle, url: url)
        } catch {
            fail("無法自動套用 DXMT", "請確認容器「\(bottle.name)」的 cxbottle.conf 可寫入，再重新開啟。若選錯容器，請用 --choose-bottle 重新選擇。\n\n\(error.localizedDescription)")
            return
        }
        do {
            try Launcher.configureWebView(bottle: bottle, url: url)
        } catch {
            fail("無法套用課金網頁相容修正", "請先用 Nexon Launcher 驗證遊戲檔案，再確認容器「\(bottle.name)」內的 ToyWebView 和 VuplexWebViewChromium 資料夾可寫入，然後重新開啟。\n\n\(error.localizedDescription)")
            return
        }
        do {
            try Launcher.configureBootConfig(bottle: bottle, url: url)
        } catch {
            fail("無法套用角色載入加速設定", "請確認容器「\(bottle.name)」內的 MabinogiMobile_Data\\boot.config 可寫入，再重新開啟。\n\n\(error.localizedDescription)")
            return
        }
        do {
            try Launcher.configureMediaFoundation(bottle: bottle, url: url)
        } catch {
            fail("無法套用技能與宣傳影片顯示修正", "請確認容器「\(bottle.name)」的 windows\\system32 和 cxbottle.conf 可寫入，再重新開啟。\n\n\(error.localizedDescription)")
            return
        }
        do {
            try Launcher.configureProcessMemory(bottle: bottle, url: url)
        } catch {
            fail("無法套用其他玩家顯示修正", "請確認容器「\(bottle.name)」的 windows\\system32 可寫入，再重新開啟。\n\n\(error.localizedDescription)")
            return
        }
        let playing = Launcher.isTaiwanGameURL(url)
        var launchWine = wine
        var backgroundMode = GameBackgroundLoad.Mode.priority
        if playing, let runtime = ZhuyinRuntime.installation(for: wine, useInput: !CommandLine.arguments.contains("--no-zhuyin")) {
            do {
                launchWine = try ZhuyinRuntime.prepare(runtime)
                if runtime.modules.contains(.dock), BottleGraphics.supportsDXMT(wine: wine) {
                    backgroundMode = .frameRate
                }
            } catch {
                let alert = NSAlert()
                alert.messageText = "無法建立啟動器專用的 Wine 副本"
                alert.informativeText = "請確認 Mac 有足夠空間，且帳號可寫入「資源庫」中的 Caches 資料夾。若繼續使用原本的 CrossOver，其他玩家顯示等相容修正可能無法生效。\n\n\(error.localizedDescription)"
                alert.addButton(withTitle: "繼續開啟遊戲")
                alert.addButton(withTitle: "取消")
                NSApp.activate(ignoringOtherApps: true)
                guard alert.runModal() == .alertFirstButtonReturn else { terminateIfIdle(); return }
            }
        } else if !playing, URL(string: url)?.host?.lowercased() != "play", activeGameWine?.bottle == bottle.directory,
                  let session = activeGameWine {
            // The browser can return an authentication URL while Nexon is waiting.
            launchWine = session.wine
        }
        let id = UUID(), task = Process()
        let ordinaryPlay = url == Launcher.gameURL
        let previous = ordinaryPlay ? GameExitProcesses.previousSession(in: bottle) : nil
        let diagnostics = previous?.diagnosticFile()
        task.executableURL = launchWine
        task.arguments = Launcher.arguments(bottle: bottle, url: url, diagnoseSync: diagnostics != nil)
        var environment = Launcher.environment(
            bottle: bottle,
            inherited: ProcessInfo.processInfo.environment,
            taiwanVideoFix: Launcher.isTaiwanGameURL(url))
        if playing, UserDefaults.standard.bool(forKey: "LimitGameTo30FPS"),
           BottleGraphics.supportsDXMT(wine: wine) {
            BottleGraphics.limitGameFrames(in: &environment, bottle: bottle)
        }
        // The same private driver also handles a browser login callback for this bottle.
        environment["MABINOGI_NEXON_MINIWINDOW"] = launchWine == wine ? nil : "1"
        task.environment = environment
        task.standardOutput = FileHandle.nullDevice
        task.standardError = diagnostics ?? FileHandle.nullDevice
        task.terminationHandler = { [weak self] finishedTask in
            let status = finishedTask.terminationStatus
            DispatchQueue.main.async {
                guard let self else { return }
                self.jobs.removeValue(forKey: id)
                if status != 0, self.jobs.isEmpty {
                    if ordinaryPlay {
                        // A login callback, a new request or an observed game
                        // supersedes the failed process, including late exits.
                        guard self.playRequest == id else {
                            self.terminateIfIdle()
                            return
                        }
                        if let recovery = self.startupRecovery, let previous, let diagnostics,
                           previous.missingSyncService(status: status, reason: finishedTask.terminationReason,
                                                       diagnostics: diagnostics) {
                            recovery.recoverDisconnectedSession(previous)
                            return
                        }
                        self.cancelStartupRecovery()
                    }
                    self.fail("CrossOver 無法啟動 Nexon", "請確認容器「\(bottle.name)」和所在磁碟可存取。若剛重新登入 Mac，請等下載或更新完成後，在 CrossOver 選取此容器，按「結束所有應用程式」再重開。\n\nCrossOver 結束代碼 \(status)")
                    return
                }
                if status == 0, self.playRequest == id, diagnostics != nil { self.startupRecovery?.start() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    self.terminateIfIdle()
                }
            }
        }
        do {
            jobs[id] = task
            try task.run()
            if playing {
                if mayRestart, clipRepairs.insert(bottle.directory).inserted {
                    DispatchQueue.global(qos: .utility).async {
                        BottleVideoClips.recoverIncompleteDownloads(in: bottle)
                        DispatchQueue.main.async {
                            self.clipRepairs.remove(bottle.directory)
                            self.terminateIfIdle()
                        }
                    }
                }
                activeGameWine = (bottle.directory, launchWine)
                let monitor = GameExitMonitor(bottle: bottle, wine: wine, alternateWine: launchWine)
                gameExitMonitor = monitor
                if ordinaryPlay {
                    let recovery = NexonStartupRecovery(bottle: bottle, wine: launchWine,
                                                        processes: monitor.processes, mayRestart: mayRestart) { [weak self] result in
                        guard let self else { return }
                        self.startupRecovery = nil
                        switch result {
                        case .leaveRunning: self.terminateIfIdle()
                        case .retry:
                            self.gameExitMonitor?.stop()
                            self.gameExitMonitor = nil
                            self.runClient(wine: wine, bottle: bottle, url: Launcher.gameURL, mayRestart: false)
                        case .failed:
                            self.fail("Nexon Launcher 仍未開啟遊戲", "請在 CrossOver 選取「\(bottle.name)」容器，確認下載或更新完成後，按「結束所有應用程式」，再從「瑪奇 Mobile 啟動」開啟。")
                        case .disconnected:
                            self.fail("上次登入的 CrossOver 連線已失效", "無法安全重開「\(bottle.name)」容器。請先儲存工作，等下載或更新完成，再到 CrossOver 選取此容器，按「結束所有應用程式」後重新開啟瑪奇。\n\nCrossOver 結束代碼 1（MSync）")
                        }
                    }
                    playRequest = id
                    startupRecovery = recovery
                    // A previous login's helpers look busy to the ordinary
                    // observer. Let Wine report its sync status first.
                    if diagnostics == nil { recovery.start() }
                }
                let reduceLoad = GameBackgroundLoad.isEnabled()
                monitor.start(backgroundMode: reduceLoad ? backgroundMode : nil, onGame: { [weak self] in
                    self?.cancelStartupRecovery()
                    if ZhuyinRuntime.supportedSource(for: wine) != nil {
                        Launcher.startFocusRecovery(wine: launchWine, bottle: bottle)
                    }
                }) { [weak self] in
                    self?.gameExitMonitor = nil
                    self?.activeGameWine = nil
                    self?.terminateIfIdle()
                }
            }
        } catch {
            jobs.removeValue(forKey: id)
            fail("無法啟動 Nexon", "請確認 CrossOver 與選定容器內的 Nexon Launcher 仍在原本的位置。")
        }
    }

    private func cancelStartupRecovery() {
        playRequest = nil
        startupRecovery?.cancel()
        startupRecovery = nil
    }

    private func terminateIfIdle() {
        if jobs.isEmpty && clipRepairs.isEmpty && gameExitMonitor == nil && legacyRestart == nil && startupRecovery == nil {
            NSApp.terminate(nil)
        }
    }
}

if CommandLine.arguments.dropFirst().first == "--make-app-icon" {
    let arguments = CommandLine.arguments
    guard arguments.count == 4 else {
        fputs("用法：--make-app-icon INPUT_IMAGE OUTPUT.iconset\n", stderr)
        exit(2)
    }
    do {
        try AppIcon.makeIconset(from: URL(fileURLWithPath: arguments[2]),
                               at: URL(fileURLWithPath: arguments[3], isDirectory: true))
        exit(0)
    } catch {
        fputs("無法製作啟動器圖示。\(error.localizedDescription)\n", stderr)
        exit(1)
    }
}

// Remember before LaunchServices sees the new App, since registration alone may
// select it when the previous handler was only an implicit system choice.
if CommandLine.arguments.contains("--remember-handler") {
    if UserDefaults.standard.string(forKey: "PreviousNXLHandlerPath") == nil,
       let previous = NSWorkspace.shared.urlForApplication(toOpen: URL(string: Launcher.gameURL)!),
       Bundle(url: previous)?.bundleIdentifier != Bundle.main.bundleIdentifier {
        UserDefaults.standard.set(previous.path, forKey: "PreviousNXLHandlerPath")
    }
    exit(0)
}
if CommandLine.arguments.contains("--restore-handler") {
    let current = NSWorkspace.shared.urlForApplication(toOpen: URL(string: Launcher.gameURL)!)
    if let current, Bundle(url: current)?.bundleIdentifier == Bundle.main.bundleIdentifier,
       let previous = UserDefaults.standard.string(forKey: "PreviousNXLHandlerPath"),
       FileManager.default.fileExists(atPath: previous) {
        var finished = false
        var failed = false
        NSWorkspace.shared.setDefaultApplication(at: URL(fileURLWithPath: previous), toOpenURLsWithScheme: "nxl") { error in
            DispatchQueue.main.async { failed = error != nil; finished = true }
        }
        while !finished { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1)) }
        guard !failed else { fputs("無法還原登入處理程式，已保留 App。\n", stderr); exit(1) }
        UserDefaults.standard.removeObject(forKey: "PreviousNXLHandlerPath")
        print("已還原原本的 Nexon 連結處理程式。")
    }
    exit(0)
}

// A local test path that only modifies temporary fixtures.
if CommandLine.arguments.contains("--self-test") {
    testGameExitTracker()
    precondition(Launcher.focusHelper != nil, "Missing MabinogiFocus.exe")
    let invalid = ["", "https://example.com", "nxl://play/1\n", "nxl://play/1\t", "nxl://play/1\u{7f}", "nxl:" + String(repeating: "a", count: 32_768)]
    precondition(invalid.allSatisfy { !Launcher.validURL($0) })
    precondition(Launcher.validURL(Launcher.gameURL))
    precondition(Launcher.validURL("NXL://example?value=a%20b"))
    precondition(["..", "-x", "a/b", "a\\b", "a\n"].allSatisfy { !Launcher.validBottle($0) })
    let sample = "nxl://example?value=$(touch%20SHOULD_NOT_EXIST)&quote='test'"
    precondition(Launcher.bottleRoot(configuredPath: nil) == Launcher.defaultBottles)
    precondition(Launcher.bottleRoot(configuredPath: "relative/path") == Launcher.defaultBottles)
    let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    do {
        defer { try? FileManager.default.removeItem(at: temporary) }
        let cleanupRoot = temporary.appendingPathComponent("cleanup")
        let installed = cleanupRoot.appendingPathComponent(AppRelease.appName)
        let marker = Data(AppRelease.appName.utf8)
        func testBundle(_ app: URL, version: String) throws {
            let contents = app.appendingPathComponent("Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            let info = ["CFBundleIdentifier": Bundle.main.bundleIdentifier!, "CFBundleShortVersionString": version]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
        }
        func stagingFixture(_ suffix: String = UUID().uuidString, version: String = "0.1.38") throws -> URL {
            let stage = cleanupRoot.appendingPathComponent(AppUpdateInstaller.stagingPrefix + suffix)
            try testBundle(stage.appendingPathComponent("previous.app"), version: version)
            return stage
        }
        try testBundle(installed, version: "0.1.38")
        let legacyStage = try stagingFixture(version: "0.1.37")
        let backup = try stagingFixture("backup"), interrupted = try stagingFixture()
        let finished = try stagingFixture(), unrelated = try stagingFixture()
        for stage in [backup, finished, unrelated] { try marker.write(to: stage.appendingPathComponent(".installed")) }
        try Data().write(to: unrelated.appendingPathComponent("notes"))
        AppUpdateInstaller.removeLeftovers(beside: installed)
        precondition(!FileManager.default.fileExists(atPath: legacyStage.path))
        precondition(!FileManager.default.fileExists(atPath: finished.path))
        for stage in [backup, interrupted, unrelated] {
            precondition(FileManager.default.fileExists(atPath: stage.appendingPathComponent("previous.app").path))
        }
        let root = Launcher.bottleRoot(configuredPath: temporary.appendingPathComponent("External SSD/Bottles").path)
        let bottle = NexonBottle(directory: root.appendingPathComponent("容器 with spaces"), programFiles: "Program Files (x86)")
        try FileManager.default.createDirectory(at: bottle.clientDirectory, withIntermediateDirectories: true)
        precondition(Launcher.availableBottles(in: root).isEmpty)
        try Data().write(to: bottle.executable)
        let bottles = Launcher.availableBottles(in: root)
        precondition(bottles.count == 1 && bottles.first?.executable.path == bottle.executable.path)
        precondition(Launcher.availableBottles(in: temporary.appendingPathComponent("Unmounted")).isEmpty)
        let config = bottle.directory.appendingPathComponent("cxbottle.conf")
        let otherBottle = root.appendingPathComponent("另一個容器", isDirectory: true)
        try FileManager.default.createDirectory(at: otherBottle, withIntermediateDirectories: true)
        let otherConfig = otherBottle.appendingPathComponent("cxbottle.conf")
        let generic = NexonBottle(directory: otherBottle, programFiles: "Program Files")
        try FileManager.default.createDirectory(at: generic.clientDirectory, withIntermediateDirectories: true)
        try Data().write(to: generic.executable)

        func resolvedPath(_ candidates: [NexonBottle], savedPath: String? = nil, legacyName: String? = nil,
                          url: String = Launcher.gameURL, forcePicker: Bool = false) -> String? {
            Launcher.preferredBottle(from: candidates, savedPath: savedPath, legacyName: legacyName,
                                     url: url, forcePicker: forcePicker)?.directory.path
        }
        func addGameMarker(to candidate: NexonBottle) throws {
            let executable = candidate.taiwanGameExecutable
            try FileManager.default.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([0x4D, 0x5A]).write(to: executable)
        }

        let candidates = Launcher.availableBottles(in: root)
        precondition(candidates.count == 2 && resolvedPath([generic]) == nil && resolvedPath(candidates) == nil)
        try addGameMarker(to: bottle)
        let gameOnly = NexonBottle(directory: root.appendingPathComponent("Only game files"), programFiles: "Program Files")
        try addGameMarker(to: gameOnly)
        precondition(Launcher.availableBottles(in: root).count == 2)
        precondition(resolvedPath(candidates) == bottle.directory.path)
        precondition(resolvedPath(candidates, savedPath: generic.directory.path) == generic.directory.path)
        precondition(resolvedPath(candidates, savedPath: "/Volumes/Offline/Bottles/Unavailable") == nil)
        precondition(resolvedPath(candidates, legacyName: bottle.name) == nil)
        precondition(resolvedPath(candidates, forcePicker: true) == nil)
        precondition(resolvedPath(candidates, savedPath: bottle.directory.path, forcePicker: true) == nil)
        precondition(resolvedPath(candidates, url: "nxl://login/callback") == nil)
        precondition(resolvedPath(candidates, savedPath: bottle.directory.path, url: "nxl://login/callback") == bottle.directory.path)
        let legacy = NexonBottle(directory: Launcher.defaultBottles.appendingPathComponent(bottle.name), programFiles: bottle.programFiles)
        precondition(resolvedPath(candidates + [legacy], legacyName: bottle.name) == legacy.directory.path)
        try addGameMarker(to: generic)
        precondition(resolvedPath(candidates) == nil)
        precondition(resolvedPath(candidates, savedPath: bottle.directory.path) == bottle.directory.path)

        let original = Data("[Bottle]\r\n\"Description\" = \"遊戲\"\r\n\"CX_GRAPHICS_BACKEND\" = \"outside\"\r\n[environmentvariables] ; comment\r\n\"WINEMSYNC\" = \"1\"\r\n\"cx_graphics_backend\" = \"d3dmetal\" ; manual choice\r\n".utf8)
        let expected = Data("[Bottle]\r\n\"Description\" = \"遊戲\"\r\n\"CX_GRAPHICS_BACKEND\" = \"outside\"\r\n[environmentvariables] ; comment\r\n\"WINEMSYNC\" = \"1\"\r\n\"CX_GRAPHICS_BACKEND\" = \"dxmt\" ; manual choice\r\n".utf8)
        try original.write(to: config)
        try original.write(to: otherConfig)
        var capped = ["OTHER": "retained"]
        BottleGraphics.limitGameFrames(in: &capped, bottle: bottle)
        precondition(capped == ["OTHER": "retained", "DXMT_CONFIG": "[MabinogiMobile.exe];d3d11.preferredMaxFrameRate=30"])
        for key in ["DXMT_CONFIG", "DXMT_CONFIG_FILE"] {
            var custom = [key: "existing"]
            BottleGraphics.limitGameFrames(in: &custom, bottle: bottle)
            precondition(custom == [key: "existing"])
        }
        let userConfig = bottle.taiwanGameExecutable.deletingLastPathComponent().appendingPathComponent("dxmt.conf")
        try Data().write(to: userConfig)
        var unchanged = [String: String]()
        BottleGraphics.limitGameFrames(in: &unchanged, bottle: bottle)
        precondition(unchanged.isEmpty)
        try FileManager.default.removeItem(at: userConfig)
        try Data("DXMT_CONFIG_FILE = user.conf".utf8).write(to: config)
        BottleGraphics.limitGameFrames(in: &unchanged, bottle: bottle)
        precondition(unchanged.isEmpty)
        try original.write(to: config)
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: config.path)

        let fixtureCrossOver = temporary.appendingPathComponent("CrossOver.app/Contents/SharedSupport/CrossOver")
        let fixtureWine = fixtureCrossOver.appendingPathComponent("bin/wine")
        try Launcher.configureGraphics(wine: fixtureWine, bottle: bottle, url: Launcher.gameURL)
        let withoutDriver = try Data(contentsOf: config)
        precondition(withoutDriver == original)

        let driver = fixtureCrossOver.appendingPathComponent("lib/dxmt")
        for relativePath in ["x86_64-windows/d3d11.dll", "x86_64-windows/dxgi.dll", "x86_64-unix/winemetal.so"] {
            let file = driver.appendingPathComponent(relativePath)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: file)
        }
        try Launcher.configureGraphics(wine: fixtureWine, bottle: bottle, url: "nxl://login/callback")
        try Launcher.configureGraphics(wine: fixtureWine, bottle: bottle, url: "nxl://play/12345")
        let afterCallbacks = try Data(contentsOf: config)
        precondition(afterCallbacks == original)

        if BottleGraphics.supportsDXMT(wine: fixtureWine) {
            try Launcher.configureGraphics(wine: fixtureWine, bottle: bottle, url: "NXL://play/59826")
        } else {
            try BottleGraphics.applyDXMT(to: bottle)
        }
        let saved = try Data(contentsOf: config)
        let untouched = try Data(contentsOf: otherConfig)
        let attributes = try FileManager.default.attributesOfItem(atPath: config.path)
        precondition(saved == expected && untouched == original)
        precondition(attributes[.posixPermissions] as? Int == 0o640)
        try BottleGraphics.applyDXMT(to: bottle)
        let secondWrite = try FileManager.default.attributesOfItem(atPath: config.path)
        precondition(secondWrite[.systemFileNumber] as? NSNumber == attributes[.systemFileNumber] as? NSNumber)

        let missingSection = "[Bottle]\n\"Template\" = \"win10_64\""
        precondition(BottleGraphics.configurationSelectingDXMT(missingSection) ==
            missingSection + "\n[EnvironmentVariables]\n\"CX_GRAPHICS_BACKEND\" = \"dxmt\"\n")
        let missingKey = "[EnvironmentVariables]\n;\"CX_GRAPHICS_BACKEND\" = \"auto\"\n[Other]\n"
        precondition(BottleGraphics.configurationSelectingDXMT(missingKey) ==
            "[EnvironmentVariables]\n;\"CX_GRAPHICS_BACKEND\" = \"auto\"\n\"CX_GRAPHICS_BACKEND\" = \"dxmt\"\n[Other]\n")

        try FileManager.default.removeItem(at: config)
        try FileManager.default.createSymbolicLink(at: config, withDestinationURL: otherConfig)
        do {
            try BottleGraphics.applyDXMT(to: bottle)
            preconditionFailure("DXMT must not modify a linked configuration")
        } catch {
            let linkedTarget = try Data(contentsOf: otherConfig)
            precondition(linkedTarget == original)
        }

        let toy = bottle.taiwanToyWebViewHelper.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: toy, withIntermediateDirectories: true)
        let helper = bottle.taiwanToyWebViewHelper
        let savedOriginal = toy.appendingPathComponent(BottleWebView.originalName)
        let fakeGameHelper = Data(repeating: 0x41, count: 200_000) + Data("not-a-wrapper".utf8)
        try fakeGameHelper.write(to: helper)
        try Launcher.configureWebView(bottle: bottle, url: Launcher.gameURL)
        precondition(FileManager.default.fileExists(atPath: savedOriginal.path))
        precondition(BottleWebView.isInstalledWrapper(at: helper))
        let firstOriginal = try Data(contentsOf: savedOriginal)
        precondition(firstOriginal == fakeGameHelper)
        try Launcher.configureWebView(bottle: bottle, url: Launcher.gameURL)
        let afterIdempotent = try FileManager.default.attributesOfItem(atPath: helper.path)
        try fakeGameHelper.write(to: helper)
        try Launcher.configureWebView(bottle: bottle, url: Launcher.gameURL)
        precondition(BottleWebView.isInstalledWrapper(at: helper))
        let restoredOriginal = try Data(contentsOf: savedOriginal)
        precondition(restoredOriginal == fakeGameHelper)
        precondition(afterIdempotent[.systemFileNumber] as? NSNumber != nil)
        try Launcher.configureWebView(bottle: bottle, url: "nxl://play/12345")
        precondition(BottleWebView.isInstalledWrapper(at: helper))

        let fm = FileManager.default
        let priorWrapper = try Data(contentsOf: helper) + Data([0])
        try fm.removeItem(at: savedOriginal)
        try priorWrapper.write(to: helper)
        do {
            try BottleWebView.apply(to: bottle)
            preconditionFailure("A previous wrapper must not become its own original")
        } catch CocoaError.fileReadCorruptFile {}
        precondition(!fm.fileExists(atPath: savedOriginal.path))
        try priorWrapper.write(to: savedOriginal)
        try fakeGameHelper.write(to: helper)
        let directoryProxy = toy.appendingPathComponent("dxgi.dll")
        try fm.createDirectory(at: directoryProxy, withIntermediateDirectories: true)
        let kept = directoryProxy.appendingPathComponent("keep")
        try fakeGameHelper.write(to: kept)
        let linkedProxy = toy.appendingPathComponent("d3d11.dll")
        try fm.createSymbolicLink(at: linkedProxy, withDestinationURL: kept)
        let externalProxy = otherBottle.appendingPathComponent("dxgi.dll")
        try fakeGameHelper.write(to: externalProxy)
        let vuplex = bottle.taiwanVuplexChromiumDirectory
        try fm.createSymbolicLink(at: vuplex, withDestinationURL: otherBottle)
        do {
            try BottleWebView.apply(to: bottle)
            preconditionFailure("A WebView directory must stay in the bottle")
        } catch CocoaError.fileWriteInvalidFileName {}
        precondition((try? Data(contentsOf: externalProxy)) == fakeGameHelper)
        try fm.removeItem(at: vuplex)
        try fm.createDirectory(at: vuplex, withIntermediateDirectories: true)
        try fakeGameHelper.write(to: vuplex.appendingPathComponent("Vuplex WebView.vuplex"))
        try BottleWebView.apply(to: bottle)
        let savedVuplex = vuplex.appendingPathComponent("Vuplex WebView.mabinogi-original.exe")
        try fm.removeItem(at: savedVuplex)
        try BottleWebView.apply(to: bottle)
        precondition((try? Data(contentsOf: savedVuplex)) == fakeGameHelper)
        precondition((try? Data(contentsOf: savedOriginal)) == fakeGameHelper)
        precondition((try? Data(contentsOf: linkedProxy)) == fakeGameHelper)

        let boot = bottle.taiwanBootConfig
        try FileManager.default.createDirectory(at: boot.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("gfx-enable-gfx-jobs=1\nmax-chunks-per-shader=2\nwait-for-native-debugger=0\n".utf8).write(to: boot)
        try Launcher.configureBootConfig(bottle: bottle, url: Launcher.gameURL)
        let optimized = String(decoding: try Data(contentsOf: boot), as: UTF8.self)
        precondition(optimized.contains("max-chunks-per-shader=\(BottleBootConfig.recommendedShaderChunks())"))
        precondition(optimized.contains("job-worker-count=\(BottleBootConfig.recommendedJobWorkers())"))
        precondition(optimized.contains("gpu-skinning=1"))
        try Launcher.configureBootConfig(bottle: bottle, url: "nxl://play/12345")
        let afterIgnoredURL = String(decoding: try Data(contentsOf: boot), as: UTF8.self)
        precondition(afterIgnoredURL == optimized)

        let clips = bottle.directory.appendingPathComponent(
            "drive_c/users/crossover/AppData/LocalLow/devCAT/瑪奇 Mobile/VideoClips")
        let clipsRoot = clips.appendingPathComponent("Trailers@zh")
        try FileManager.default.createDirectory(at: clipsRoot, withIntermediateDirectories: true)
        let trailerName = "Fixture_trailer!deadbeef.mp4"
        let partial = clipsRoot.appendingPathComponent(trailerName + ".downloading")
        try Data([0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70] + Data(count: 16)).write(to: partial)
        precondition(BottleVideoClips.relativeClipPath(from: partial, root: clips) == "Trailers@zh/\(trailerName)")
        precondition(
            BottleVideoClips.cdnURL(forRelativePath: "Trailers@zh/\(trailerName)")?.absoluteString
                == BottleVideoClips.cdnBase + "/Trailers@zh/\(trailerName)")
        precondition(!BottleVideoClips.mp4PayloadComplete(at: partial))
        precondition(!BottleVideoClips.videoClipsRoots(in: bottle).isEmpty)
        let final = clipsRoot.appendingPathComponent(trailerName)
        let stub = try Data(contentsOf: partial)
        // Simulate a failed CDN request and a concurrent game download offline.
        BottleVideoClips.recoverIncompleteDownloads(in: bottle) { _, file in
            precondition(file != partial)
            try! Data("failed".utf8).write(to: file)
            return false
        }
        precondition((try? Data(contentsOf: partial)) == stub)
        let movie = Data([0, 0, 0, 9, 109, 111, 111, 118, 1])
        let media = Data([0, 0, 0, 9, 109, 100, 97, 116, 1])
        let padding = Data([0, 0, 0, 8, 102, 114, 101, 101])
        for sample in [stub + media, stub + movie, stub + movie + media + padding.dropLast()] {
            try sample.write(to: partial)
            precondition(!BottleVideoClips.mp4PayloadComplete(at: partial, transferComplete: true))
        }
        try (stub + media + movie + padding).write(to: partial)
        precondition(BottleVideoClips.mp4PayloadComplete(at: partial))
        let unbounded = stub + movie + Data([0, 0, 0, 0, 109, 100, 97, 116, 1])
        try unbounded.write(to: partial)
        BottleVideoClips.recoverIncompleteDownloads(in: bottle) { _, _ in false }
        precondition((try? Data(contentsOf: partial)) == unbounded && !FileManager.default.fileExists(atPath: final.path))
        precondition(BottleVideoClips.mp4PayloadComplete(at: partial, transferComplete: true))
        let complete = stub + movie + media
        BottleVideoClips.recoverIncompleteDownloads(in: bottle) { _, file in
            try! complete.write(to: file)
            try! complete.write(to: partial, options: .atomic)
            return true
        }
        precondition(!FileManager.default.fileExists(atPath: final.path))
        BottleVideoClips.recoverIncompleteDownloads(in: bottle) { _, _ in
            preconditionFailure("A complete clip must not use the network")
        }
        precondition((try? Data(contentsOf: final)) == complete)
        precondition(!FileManager.default.fileExists(atPath: partial.path))

        let system32 = bottle.windowsSystem32
        try FileManager.default.createDirectory(at: system32, withIntermediateDirectories: true)
        let builtinDirectory = fixtureCrossOver.appendingPathComponent("lib/wine/x86_64-windows")
        try FileManager.default.createDirectory(at: builtinDirectory, withIntermediateDirectories: true)
        for name in ["mfplat", "mfreadwrite"] {
            let stub = Data("original-\(name)".utf8)
            try stub.write(to: system32.appendingPathComponent("\(name).dll"))
            try stub.write(to: builtinDirectory.appendingPathComponent("\(name).dll"))
        }
        try Launcher.configureMediaFoundation(bottle: bottle, url: "nxl://play/12345")
        let ignoredURLContents = try Data(contentsOf: system32.appendingPathComponent("mfplat.dll"))
        precondition(ignoredURLContents == Data("original-mfplat".utf8))
        let conf = bottle.directory.appendingPathComponent("cxbottle.conf")
        try? FileManager.default.removeItem(at: conf)
        try Data("[EnvironmentVariables]\n\"CX_GRAPHICS_BACKEND\" = \"dxmt\"\n".utf8).write(to: conf)
        try Launcher.configureMediaFoundation(bottle: bottle, url: Launcher.gameURL)
        for name in ["mfplat", "mfreadwrite"] {
            guard let bundled = BottleMediaFoundation.bundledDLL(named: name) else {
                preconditionFailure("missing Support/media/\(name)-native.dll")
            }
            let image = try Data(contentsOf: bundled)
            precondition(image.starts(with: [0x4d, 0x5a]) && image.count > 80)
            precondition(image[64..<80] != Data("Wine builtin DLL".utf8))
            let builtin = try Data(contentsOf: builtinDirectory.appendingPathComponent("\(name).dll"))
            precondition(builtin == Data("original-\(name)".utf8))
            precondition(BottleMediaFoundation.isPatchedDLL(
                at: system32.appendingPathComponent("\(name).dll"), expected: bundled))
            precondition(FileManager.default.fileExists(
                atPath: system32.appendingPathComponent("\(name).mabinogi-original.dll").path))
        }
        let confText = String(decoding: try Data(contentsOf: conf), as: UTF8.self)
        precondition(confText.contains("WINEDLLOVERRIDES") && confText.contains("mfplat,mfreadwrite=n"))
        try Launcher.configureMediaFoundation(bottle: bottle, url: Launcher.gameURL)
        // Upgrading a bottle with a prior launcher DLL must preserve the first backup.
        let installedReader = system32.appendingPathComponent("mfreadwrite.dll")
        try Data("previous-launcher".utf8).write(to: installedReader, options: .atomic)
        try Launcher.configureMediaFoundation(bottle: bottle, url: Launcher.gameURL)
        let originalReader = try Data(contentsOf: system32.appendingPathComponent("mfreadwrite.mabinogi-original.dll"))
        precondition(originalReader == Data("original-mfreadwrite".utf8))
        precondition(BottleMediaFoundation.isPatchedDLL(
            at: installedReader, expected: BottleMediaFoundation.bundledDLL(named: "mfreadwrite")!))
        let videoEnv = Launcher.environment(bottle: bottle, inherited: [:], taiwanVideoFix: true)
        precondition(videoEnv["WINEDLLOVERRIDES"] == "mfplat,mfreadwrite=n")
        precondition(
            BottleMediaFoundation.mergingOverrides("d3d11=n") == "d3d11=n;mfplat,mfreadwrite=n")
        precondition(BottleMediaFoundation.mergingOverrides("mfplat=n") == "mfplat,mfreadwrite=n")
        precondition(BottleMediaFoundation.mergingOverrides("mymfplat=n;MFPLAT.dll,other=b,n;mfreadwrite=b") ==
                     "mymfplat=n;other=b,n;mfplat,mfreadwrite=n")
        let overrides = "[EnvironmentVariables]\r\n  \"WINEDLLOVERRIDES\" = \"other=b,n;mfplat=b\" ; keep\r\n"
        try Data(overrides.utf8).write(to: conf)
        try BottleMediaFoundation.apply(to: bottle)
        try BottleMediaFoundation.apply(to: bottle)
        let merged = overrides.replacingOccurrences(of: "mfplat=b", with: "mfplat,mfreadwrite=n")
        precondition((try? Data(contentsOf: conf)) == Data(merged.utf8))

        let function = "488da42400000000534881ec900000004183f8474889d3771f65488b042530000000c740687a00000031c04881c4900000005bc30f1f40004c8d44243041b958000000ba0300000048c744242000000000ff1529c7090085c075458b442440c70348000000f30f6f442448f30f6f4c2458f30f6f5424680f114308f30f6f5c2478894304b8010000000f114b18"
        var functionBytes = [UInt8]()
        var hex = function[...]
        while !hex.isEmpty { functionBytes.append(UInt8(hex.prefix(2), radix: 16)!); hex = hex.dropFirst(2) }
        let kernelBase = Data(repeating: 0x90, count: 0x60) + Data(functionBytes) + Data(repeating: 0x90, count: 0x93) +
            Data(repeating: 0xcc, count: 32) + Data(repeating: 0x90, count: 0x40)
        let kernelBaseFile = system32.appendingPathComponent("kernelbase.dll")
        try kernelBase.write(to: kernelBaseFile)
        try Launcher.configureProcessMemory(bottle: bottle, url: "nxl://play/12345")
        let ignoredKernelBase = try Data(contentsOf: kernelBaseFile)
        precondition(ignoredKernelBase == kernelBase)
        try Launcher.configureProcessMemory(bottle: bottle, url: Launcher.gameURL)
        let patchedKernelBase = try Data(contentsOf: kernelBaseFile)
        precondition(patchedKernelBase.count == kernelBase.count && BottleProcessMemory.isPatched(patchedKernelBase))
        precondition(patchedKernelBase[0x60 + 0x84] == 0xe9 && patchedKernelBase[0x180] == 0x83)
        let kernelBaseBackup = try Data(contentsOf: system32.appendingPathComponent(BottleProcessMemory.backupName))
        precondition(kernelBaseBackup == kernelBase)
        testZhuyinRuntime(kernelBase: kernelBase, patchedKernelBase: patchedKernelBase)
        try Launcher.configureProcessMemory(bottle: bottle, url: Launcher.gameURL)
        let repatchedKernelBase = try Data(contentsOf: kernelBaseFile)
        precondition(repatchedKernelBase == patchedKernelBase)
        let unknownKernelBase = Data(repeating: 0xcc, count: 0x400)
        try unknownKernelBase.write(to: kernelBaseFile)
        try Launcher.configureProcessMemory(bottle: bottle, url: Launcher.gameURL)
        let untouchedKernelBase = try Data(contentsOf: kernelBaseFile)
        precondition(untouchedKernelBase == unknownKernelBase)
        let outside = builtinDirectory.appendingPathComponent("kernelbase.dll")
        try kernelBase.write(to: outside)
        try FileManager.default.removeItem(at: kernelBaseFile)
        try FileManager.default.createSymbolicLink(at: kernelBaseFile, withDestinationURL: outside)
        try Launcher.configureProcessMemory(bottle: bottle, url: Launcher.gameURL)
        precondition((try? Data(contentsOf: outside)) == kernelBase)
        precondition(kernelBaseFile.resolvingSymlinksInPath() == outside.resolvingSymlinksInPath())
    } catch {
        fputs("FAIL: CrossOver bottle or DXMT configuration fixture\n", stderr)
        exit(1)
    }
    let bottle = NexonBottle(directory: URL(fileURLWithPath: "/example/External SSD/Bottle with spaces"), programFiles: "Program Files (x86)")
    let args = Launcher.arguments(bottle: bottle, url: sample)
    precondition(args.contains("--nxl=" + sample))
    precondition(Array(args.prefix(4)) == ["--bottle", "Bottle with spaces", "--scope", "private"])
    let inherited = ["CX_BOTTLE_PATH": "/wrong", "CX_INITIALIZED": "501:Bottle with spaces", "LANG": "en_US.UTF-8"]
    let environment = Launcher.environment(bottle: bottle, inherited: inherited)
    precondition(environment == ["CX_BOTTLE_PATH": "/example/External SSD", "LANG": "en_US.UTF-8"])
    precondition(Launcher.flags.allSatisfy(args.contains))
    precondition(args.last == "C:\\Program Files (x86)\\Nexon\\Nexon Launcher\\bin\\front_end")
    precondition(!args.contains("--no-sandbox"))

    precondition(AppRelease.isNewer("0.1.29", than: "0.1.28") && AppRelease.isNewer("v0.2", than: "0.1.99"))
    precondition(AppRelease.isNewer("0.1.28.1", than: "0.1.28") && !AppRelease.isNewer("0.1.28", than: "0.1.28.0"))
    precondition(!AppRelease.isNewer("0.1.27", than: "0.1.28") && !AppRelease.isNewer("latest", than: "0.1.28"))
    precondition(AppRelease.versionComponents("0.1.") == nil && AppRelease.versionComponents("１.0") == nil)
    let download = "https://github.com/kimi7011/mabinogi-mobile-macos/releases/download/v0.1.29/"
    func releaseJSON(tag: String = "v0.1.29", image: String = download + "MabinogiMobileMac.dmg", prerelease: Bool = false) -> Data {
        let json: [String: Any] = ["tag_name": tag, "body": "修正", "draft": false, "prerelease": prerelease, "assets": [
            ["name": "MabinogiMobileMac.dmg", "browser_download_url": image],
            ["name": "SHA256SUMS.txt", "browser_download_url": download + "SHA256SUMS.txt"],
        ]]
        return try! JSONSerialization.data(withJSONObject: json)
    }
    precondition(AppRelease.parse(releaseJSON()) == AppRelease.Release(
        version: "0.1.29", notes: "修正", diskImage: URL(string: download + "MabinogiMobileMac.dmg")!,
        checksums: URL(string: download + "SHA256SUMS.txt")!))
    precondition(AppRelease.parse(releaseJSON(image: "https://example.com/MabinogiMobileMac.dmg")) == nil)
    precondition(AppRelease.parse(releaseJSON(prerelease: true)) == nil && AppRelease.parse(releaseJSON(tag: "nightly")) == nil)
    let digest = String(repeating: "ab", count: 32)
    precondition(AppRelease.expectedDigest(in: "\(digest)  MabinogiMobileMac.dmg\n", for: "MabinogiMobileMac.dmg") == digest)
    precondition(AppRelease.expectedDigest(in: "\(digest) *MabinogiMobileMac.dmg", for: "MabinogiMobileMac.dmg") == digest)
    precondition(AppRelease.expectedDigest(in: "abc  MabinogiMobileMac.dmg", for: "MabinogiMobileMac.dmg") == nil)
    precondition(AppRelease.plainNotes("## 更新內容\r\n\n\n- **修正** [說明](https://example.com) `x`\n\n") == "更新內容\n\n• 修正 說明 x")
    precondition(Launcher.appleScriptLiteral("/a \"b\"\\c") == "\"/a \\\"b\\\"\\\\c\"")
    precondition(!AppLocation.isTemporary(URL(fileURLWithPath: NSTemporaryDirectory())))
    print("PASS: URL validation, bottle discovery and selection, name-based launch, argument boundaries, game focus helper, compatibility flags, automatic DXMT configuration, video clip recovery, bottle-local Media Foundation install and upgrade, process memory fix, private Wine with read-only source, release updates")
    exit(0)
}
if CommandLine.arguments.contains("--check") {
    let wine = Launcher.wineURL()
    print("CrossOver found: \(wine != nil)")
    print("DXMT available: \(wine.map(BottleGraphics.supportsDXMT(wine:)) ?? false)")
    let root = Launcher.configuredBottleRoot()
    print("CrossOver bottle folder: \(root.path)")
    print("Nexon bottle found: \(!Launcher.availableBottles(in: root).isEmpty)")
    print("TCP buffers sufficient: \(Launcher.tcpBuffersSufficient())")
    exit(0)
}
let delegate = NexonBridge()
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.delegate = delegate
app.run()

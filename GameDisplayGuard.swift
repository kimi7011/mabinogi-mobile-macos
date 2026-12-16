import AppKit

// top's MEM is system accounting for WindowServer, not memory owned by the
// game. Look for sustained growth, not a single peak or a pressure event.
struct WindowServerTrend {
    struct Reading: Equatable {
        let pid: pid_t
        let mib: Double

        static func parse(_ output: String) -> Self? {
            var result: Self?
            for line in output.split(whereSeparator: \.isNewline) {
                let fields = line.split(whereSeparator: \.isWhitespace)
                guard fields.count == 3, fields[2] == "WindowServer" else { continue }
                guard result == nil, let pid = pid_t(fields[0]), pid > 0,
                      let unit = fields[1].last, let scale = ["K": 1.0 / 1024, "M": 1, "G": 1024, "T": 1048576][String(unit)],
                      let value = Double(fields[1].dropLast()), value > 0, (value * scale).isFinite else { return nil }
                result = Self(pid: pid, mib: value * scale)
            }
            return result
        }

        // Direct proc_pid_rusage for WindowServer is denied to ordinary users.
        // Read only this system account. No shell, elevated permissions or logs.
        static func read() -> Self? {
            let task = Process(), pipe = Pipe()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/top")
            task.arguments = ["-l", "1", "-F", "-R", "-user", "_windowserver", "-stats", "pid,mem,command"]
            task.standardOutput = pipe
            task.standardInput = FileHandle.nullDevice
            task.standardError = FileHandle.nullDevice
            do { try task.run() } catch { return nil }
            let timeout = DispatchWorkItem { if task.isRunning { task.terminate() } }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 4, execute: timeout)
            defer { timeout.cancel() }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            guard task.terminationStatus == 0 else { return nil }
            return parse(String(decoding: data, as: UTF8.self))
        }
    }

    private var samples: [(time: TimeInterval, value: Reading)] = []

    mutating func add(_ reading: Reading?, at time: TimeInterval) -> Bool {
        guard let reading else { samples.removeAll(); return false }
        if let last = samples.last, last.value.pid != reading.pid || !(50...75).contains(time - last.time) {
            samples.removeAll()
        }
        samples.append((time, reading))
        if samples.count > 6 { samples.removeFirst() }
        guard samples.count == 6, (290...330).contains(time - samples[0].time),
              reading.mib >= 4096, reading.mib - samples[0].value.mib >= 1024 else { return false }
        // top rounds large readings to whole GiB. A plateau between jumps
        // is normal. Require growth on both sides of the midpoint.
        return (2...3).contains { i in
            samples[i].value.mib - samples[0].value.mib >= 128 && reading.mib - samples[i].value.mib >= 128
        }
    }
}

// Runs on the game monitor's main-loop tick. A window in another Space or
// minimized in the Dock must not be counted as a visible foreground game.
final class GameDisplayGuard {
    private var game: WatchedProcess?
    private var window: CGWindowID?
    private var nextCheck: TimeInterval = 0
    private var nextReading: TimeInterval = 0
    private var trend = WindowServerTrend()
    private var pending: UUID?
    private var notice: NSPanel?
    private let locks = GameSchedulingLocks(directory: FileManager.default.temporaryDirectory)

    deinit { notice?.orderOut(nil) }

    private func resetWindow() {
        window = nil
        pending = nil
        trend = WindowServerTrend()
        notice?.orderOut(nil)
    }

    func update(_ snapshot: GameExitSnapshot?) {
        let current = snapshot?.games.count == 1 ? snapshot?.games.first : nil
        if current != game {
            resetWindow()
            notice = nil
            game = current
            nextCheck = 0
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard let game, notice?.isVisible != false else { return }
        if notice != nil, locks.interactive(game) { notice?.orderOut(nil); return }
        guard now >= nextCheck || (notice == nil && now >= nextReading && window != nil) else { return }
        nextCheck = now + 5
        guard let main = GameWindowState.mainWindow(game.pid), main.onScreen else { resetWindow(); return }
        if main.id != window { resetWindow(); window = main.id }
        // Retain the rate limit even across rapid Dock/Space transitions.
        guard notice == nil, pending == nil, now >= nextReading else { return }
        nextReading = now + 60
        let token = UUID(), started = Date()
        pending = token
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let reading = WindowServerTrend.Reading.read()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.pending == token else { return }
                self.pending = nil
                guard Date().timeIntervalSince(started) < 5,
                      let check = GameWindowState.mainWindow(game.pid), check.onScreen, check.id == main.id
                else { self.resetWindow(); return }
                guard self.trend.add(reading, at: started.timeIntervalSinceReferenceDate), let reading,
                      !self.locks.interactive(game) else { return }
                self.showNotice(mib: reading.mib)
            }
        }
    }

    // Let the player decide when it is safe to stop presenting frames. Do
    // not steal focus, interrupt input, minimize automatically or quit Wine.
    private func showNotice(mib: Double) {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 120),
                            styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.title = "瑪奇 Mobile｜WindowServer 記憶體持續增加"
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        let total = String(format: "%.1f", mib / 1024)
        let label = NSTextField(wrappingLabelWithString:
            "最近約 5 分鐘，WindowServer 的記憶體用量增加至少 1 GiB，目前約 \(total) GiB。其他 App 也會影響這個數字。\n\n掛機時可先把遊戲縮到 Dock。若活動監視器的記憶體壓力持續偏高，請正常退出遊戲。")
        label.frame = NSRect(x: 18, y: 10, width: 344, height: 100)
        panel.contentView?.addSubview(label)
        if let frame = NSScreen.main?.visibleFrame {
            panel.setFrameTopLeftPoint(NSPoint(x: frame.maxX - panel.frame.width - 16, y: frame.maxY - 16))
        }
        panel.orderFrontRegardless()
        notice = panel
    }
}

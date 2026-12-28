import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {

    private var statusItem: NSStatusItem!
    private var cpuItem: NSMenuItem!
    private var gpuItem: NSMenuItem!
    private var memItem: NSMenuItem!
    private var memRow: MemoryMenuItemView!
    private var netItem: NSMenuItem!
    private var stateItem: NSMenuItem!

    private let monitor = MonitorEngine(cpuThreshold: 0.75, gpuThreshold: 75, debounceCount: 3)

    /// Cached idle icon. Red frames are rendered per breath phase.
    private lazy var idleImage = LightRenderer.make(color: .green)

    // Breathing
    private var breathTimer: Timer?
    private var breathStart: CFTimeInterval = 0
    private var lastPhase: CGFloat = -1
    private let fadeIn: CFTimeInterval = 0.5
    private let hold: CFTimeInterval = 0.5
    private let fadeOut: CFTimeInterval = 0.5
    private var cycle: CFTimeInterval { fadeIn + hold + fadeOut }

    private var isRed = false
    private var redSince: Date?
    private var historyController: HistoryWindowController?

    /// Only play the chime if the light was red for at least this long (seconds).
    private let minRedDuration: TimeInterval = 60

    // MARK: - Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupBar()
        monitor.onUpdate = { [weak self] light, cpu, gpu, net, mem in
            DispatchQueue.main.async {
                self?.update(light == .red, cpu: cpu, gpu: gpu, net: net, memory: mem)
            }
        }
        monitor.start()
    }

    // MARK: - Status bar

    private func setupBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let btn = statusItem.button {
            btn.image = idleImage
            btn.imagePosition = .imageOnly
            btn.toolTip = "LoadLight — Idle"
        }

        let menu = NSMenu()
        menu.delegate = self
        stateItem = NSMenuItem(title: "State: 🟢 Idle", action: nil, keyEquivalent: "")
        menu.addItem(stateItem)
        cpuItem = NSMenuItem(title: "CPU: --%", action: nil, keyEquivalent: "")
        menu.addItem(cpuItem)
        gpuItem = NSMenuItem(title: "GPU: --%", action: nil, keyEquivalent: "")
        menu.addItem(gpuItem)
        memItem = NSMenuItem(title: "Memory: --", action: nil, keyEquivalent: "")
        memRow = MemoryMenuItemView()
        memItem.view = memRow
        menu.addItem(memItem)
        netItem = NSMenuItem(title: "Net ↓: --", action: nil, keyEquivalent: "")
        menu.addItem(netItem)
        menu.addItem(.separator())
        let historyItem = NSMenuItem(title: "History…", action: #selector(showHistory), keyEquivalent: "")
        historyItem.target = self
        menu.addItem(historyItem)
        menu.addItem(.separator())
        let cpuPct = Int(monitor.cpuThreshold * 100)
        let hint = NSMenuItem(title: "CPU > \(cpuPct)% or GPU > \(monitor.gpuThreshold)% → red",
                              action: nil, keyEquivalent: "")
        hint.isEnabled = false
        menu.addItem(hint)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    // MARK: - State

    private func update(_ busy: Bool, cpu: Double, gpu: Int, net: Double, memory: MemoryReading) {
        if busy != isRed {
            isRed = busy
            if busy {
                redSince = Date()
                startBreath()
            } else {
                stopBreath()
                let wasRedLongEnough: Bool = {
                    guard let start = redSince else { return false }
                    return Date().timeIntervalSince(start) >= minRedDuration
                }()
                redSince = nil
                if wasRedLongEnough { playGlass() }
            }
        }

        // Idle is re-applied on every tick instead of only on the red→green
        // transition: the status item can keep displaying the last red frame
        // (e.g. the pre-tracking snapshot restored after the menu closes), and
        // a transition-only update would leave it stuck red forever.
        if !busy {
            setStatusImage(idleImage)
        }

        let pct = Int(cpu * 100)
        let speed = ByteRate.string(net)
        statusItem.button?.toolTip = busy
            ? "High Load — CPU \(pct)%  GPU \(gpu)%  ↓ \(speed)"
            : "Idle — CPU \(pct)%  GPU \(gpu)%  ↓ \(speed)"
        stateItem?.title = busy ? "State: 🔴 Busy" : "State: 🟢 Idle"
        cpuItem?.title = "CPU: \(pct)%"
        gpuItem?.title = "GPU: \(gpu)%"
        let memText = memoryText(memory)
        memItem?.title = memText
        memRow?.update(text: memText, shading: memoryPressureShading(memory.pressure))
        netItem?.title = "Net ↓: \(speed)"
    }

    /// "Memory: 28.8 GB (45%)   Swap: 1.2 / 5.0 GB" — physical RAM usage
    /// followed by swap usage.
    private func memoryText(_ memory: MemoryReading) -> String {
        let gib = Double(memory.usedBytes) / 1_073_741_824
        let pct = Int((memory.fraction * 100).rounded())
        let swap = memory.swap.map {
            "\(memorySize($0.usedBytes)) / \(memorySize($0.totalBytes))"
        } ?? "--"
        return "Memory: \(String(format: "%.1f", gib)) GB (\(pct)%)   Swap: \(swap)"
    }

    private func memorySize(_ bytes: UInt64) -> String {
        let gib = Double(bytes) / 1_073_741_824
        if gib >= 1 {
            return String(format: "%.1f GB", gib)
        }
        return String(format: "%.0f MB", Double(bytes) / 1_048_576)
    }

    private func memoryPressureShading(_ pressure: MemoryPressure) -> NSColor? {
        switch pressure {
        case .warning:  return NSColor.systemYellow.withAlphaComponent(0.35)
        case .critical: return NSColor.systemRed.withAlphaComponent(0.35)
        case .normal:   return nil
        }
    }

    // MARK: - Status item image

    /// Single entry point for changing the icon. Marks the button for display
    /// even when the image object is unchanged, because the menu bar item can
    /// retain a stale snapshot until it is explicitly invalidated.
    private func setStatusImage(_ image: NSImage, force: Bool = false) {
        guard let button = statusItem.button else { return }
        if force || button.image !== image {
            button.image = image
        }
        button.needsDisplay = true
    }

    /// Re-renders the icon for the current state. Used after the menu closes,
    /// where AppKit may have restored the item's snapshot from before tracking.
    private func refreshStatusImage() {
        if isRed {
            renderBreathFrame(force: true)
        } else {
            setStatusImage(LightRenderer.make(color: .green), force: true)
        }
    }

    // MARK: - NSMenuDelegate

    func menuDidClose(_ menu: NSMenu) {
        refreshStatusImage()
        statusItem.button?.displayIfNeeded()
    }

    // MARK: - History

    @objc private func showHistory() {
        if historyController == nil {
            historyController = HistoryWindowController(monitor: monitor)
        }
        historyController?.present()
    }

    // MARK: - Breathing

    private func startBreath() {
        breathStart = CACurrentMediaTime()
        lastPhase = -1
        breathTimer?.invalidate()
        breathTimer = Timer.scheduledTimer(withTimeInterval: 1/30, repeats: true) { [weak self] _ in
            self?.renderBreathFrame()
        }
        renderBreathFrame(force: true)
    }

    /// Draws one breathing frame. Always runs on the main thread (the timer is
    /// scheduled on the main run loop), so the frame is applied synchronously
    /// and can never land after the green icon from a later state change.
    private func renderBreathFrame(force: Bool = false) {
        guard isRed else { return }
        let t = (CACurrentMediaTime() - breathStart).truncatingRemainder(dividingBy: cycle)
        let phase: CGFloat
        if t < fadeIn        { phase = CGFloat((1 - cos((t / fadeIn) * .pi)) / 2) }
        else if t < fadeIn + hold { phase = 1 }
        else {
            let p = (t - fadeIn - hold) / fadeOut
            phase = CGFloat((1 + cos(p * .pi)) / 2)
        }
        guard force || phase != lastPhase else { return }
        lastPhase = phase
        setStatusImage(LightRenderer.make(color: .red, breath: phase, breathing: true))
    }

    private func stopBreath() {
        breathTimer?.invalidate(); breathTimer = nil; lastPhase = -1
    }

    // MARK: - Sound

    private func playGlass() {
        if let s = NSSound(named: "Glass") { s.volume = 1.0; s.play() }
        else { NSSound.beep() }
    }

    @objc private func quit() {
        monitor.stop(); stopBreath(); NSApp.terminate(nil)
    }
}

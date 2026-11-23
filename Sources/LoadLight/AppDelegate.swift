import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {

    private var statusItem: NSStatusItem!
    private var cpuItem: NSMenuItem!
    private var gpuItem: NSMenuItem!
    private var netItem: NSMenuItem!
    private var stateItem: NSMenuItem!

    private let monitor = MonitorEngine(cpuThreshold: 0.75, gpuThreshold: 75, debounceCount: 3)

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
        monitor.onUpdate = { [weak self] light, cpu, gpu, net in
            DispatchQueue.main.async {
                self?.update(light == .red, cpu: cpu, gpu: gpu, net: net)
            }
        }
        monitor.start()
    }

    // MARK: - Status bar

    private func setupBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let btn = statusItem.button {
            btn.image = LightRenderer.make(color: .green)
            btn.imagePosition = .imageOnly
            btn.toolTip = "LoadLight — Idle"
        }

        let menu = NSMenu()
        stateItem = NSMenuItem(title: "State: 🟢 Idle", action: nil, keyEquivalent: "")
        menu.addItem(stateItem)
        cpuItem = NSMenuItem(title: "CPU: --%", action: nil, keyEquivalent: "")
        menu.addItem(cpuItem)
        gpuItem = NSMenuItem(title: "GPU: --%", action: nil, keyEquivalent: "")
        menu.addItem(gpuItem)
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

    private func update(_ busy: Bool, cpu: Double, gpu: Int, net: Double) {
        if busy != isRed {
            isRed = busy
            if busy {
                redSince = Date()
                startBreath()
            } else {
                stopBreath()
                statusItem.button?.image = LightRenderer.make(color: .green)
                let wasRedLongEnough: Bool = {
                    guard let start = redSince else { return false }
                    return Date().timeIntervalSince(start) >= minRedDuration
                }()
                redSince = nil
                if wasRedLongEnough { playGlass() }
            }
        }

        let pct = Int(cpu * 100)
        let speed = ByteRate.string(net)
        statusItem.button?.toolTip = busy
            ? "High Load — CPU \(pct)%  GPU \(gpu)%  ↓ \(speed)"
            : "Idle — CPU \(pct)%  GPU \(gpu)%  ↓ \(speed)"
        stateItem?.title = busy ? "State: 🔴 Busy" : "State: 🟢 Idle"
        cpuItem?.title = "CPU: \(pct)%"
        gpuItem?.title = "GPU: \(gpu)%"
        netItem?.title = "Net ↓: \(speed)"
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
            guard let self, self.isRed else { return }
            let t = (CACurrentMediaTime() - self.breathStart).truncatingRemainder(dividingBy: self.cycle)
            let phase: CGFloat
            if t < self.fadeIn        { phase = CGFloat((1 - cos((t / self.fadeIn) * .pi)) / 2) }
            else if t < self.fadeIn + self.hold { phase = 1 }
            else {
                let p = (t - self.fadeIn - self.hold) / self.fadeOut
                phase = CGFloat((1 + cos(p * .pi)) / 2)
            }
            guard phase != self.lastPhase else { return }
            self.lastPhase = phase
            DispatchQueue.main.async {
                self.statusItem.button?.image = LightRenderer.make(color: .red, breath: phase, breathing: true)
            }
        }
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

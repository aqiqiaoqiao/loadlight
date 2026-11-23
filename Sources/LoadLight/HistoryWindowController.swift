import AppKit

// MARK: - Chart

/// Draws CPU/GPU load (left axis, 0–100%) and download rate (right axis).
final class HistoryChartView: NSView {

    var samples: [LoadSample] = [] { didSet { needsDisplay = true } }
    /// CPU limit as a fraction (0…1).
    var cpuLimit: Double = 0.75 { didSet { needsDisplay = true } }
    /// GPU limit as a percentage (0…100).
    var gpuLimit: Double = 75 { didSet { needsDisplay = true } }

    private let windowDuration: TimeInterval = MonitorEngine.historyDuration
    /// A longer gap between samples (sleep, stalled timer) breaks the line.
    private let gapLimit: TimeInterval = 10

    private let axisFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular)

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        updateLayerColors()
        setAccessibilityLabel("CPU, GPU and download speed history")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateLayerColors()
    }

    private func updateLayerColors() {
        layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.6).cgColor
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let plot = plotRect
        drawAxes(in: plot)

        guard samples.count >= 2 else {
            drawCentered("Collecting data…", in: plot, color: .tertiaryLabelColor)
            return
        }

        let now = Date()
        let netScale = netScaleMax(now: now)
        drawNetAxis(in: plot, scale: netScale)

        ctx.saveGState()
        ctx.clip(to: plot)
        drawSeries(samples, value: { $0.netDown }, scaleMax: netScale,
                   color: .systemBlue, width: 1.4, now: now, plot: plot)
        drawSeries(samples, value: { $0.cpu * 100 }, scaleMax: 100,
                   color: .systemGreen, now: now, plot: plot)
        drawSeries(samples, value: { Double($0.gpu) }, scaleMax: 100,
                   color: .systemRed, now: now, plot: plot)
        ctx.restoreGState()

        drawLimits(in: plot)
        drawEndpointDots(now: now, netScale: netScale, plot: plot)
    }

    private var plotRect: CGRect {
        CGRect(x: 40, y: 10,
               width: max(20, bounds.width - 40 - 58),
               height: max(20, bounds.height - 10 - 26))
    }

    /// Ceiling for the download-rate axis: a 1/2/5 × 10^n value covering the
    /// visible peak, never below 1 KB/s so the axis is not degenerate.
    private func netScaleMax(now: Date) -> Double {
        let cutoff = now.addingTimeInterval(-windowDuration - 60)
        let peak = samples.filter { $0.time >= cutoff }.map(\.netDown).max() ?? 0
        return Self.niceCeiling(max(peak, 1024))
    }

    private static func niceCeiling(_ value: Double) -> Double {
        guard value > 0 else { return 1 }
        let exponent = pow(10, floor(log10(value)))
        let fraction = value / exponent
        let nice: Double = fraction <= 1 ? 1 : fraction <= 2 ? 2 : fraction <= 5 ? 5 : 10
        return nice * exponent
    }

    /// Minute-aligned x-axis labels for the current window, e.g. -5m … -1m, now.
    private var timeTicks: [String] {
        let minutes = max(1, Int(windowDuration / 60))
        let step: Int
        switch minutes {
        case ...6:  step = 1
        case ...15: step = 5
        case ...45: step = 10
        default:    step = 15
        }
        var labels: [String] = []
        var remaining = minutes
        while remaining > 0 {
            labels.append("-\(remaining)m")
            remaining -= step
        }
        labels.append("now")
        return labels
    }

    private func drawAxes(in plot: CGRect) {
        let grid = NSColor.separatorColor.withAlphaComponent(0.55)
        let rule = NSBezierPath()
        rule.lineWidth = 1

        for pct in stride(from: 0, through: 100, by: 25) {
            let y = plot.maxY - plot.height * CGFloat(pct) / 100
            grid.setStroke()
            NSBezierPath.strokeLine(from: CGPoint(x: plot.minX, y: y),
                                    to: CGPoint(x: plot.maxX, y: y))
            drawRightAligned("\(pct)%", at: CGPoint(x: plot.minX - 6, y: y - 5),
                             color: .tertiaryLabelColor)
        }

        // Vertical time ticks: -5m, -4m, … , now for the 5-minute window.
        let labels = timeTicks
        for (i, label) in labels.enumerated() {
            let x = plot.minX + plot.width * CGFloat(i) / CGFloat(labels.count - 1)
            grid.setStroke()
            NSBezierPath.strokeLine(from: CGPoint(x: x, y: plot.minY),
                                    to: CGPoint(x: x, y: plot.maxY))
            if i == labels.count - 1 {
                drawRightAligned(label, at: CGPoint(x: plot.maxX + 2, y: plot.maxY + 5),
                                 color: .tertiaryLabelColor)
            } else if i == 0 {
                drawLeftAligned(label, at: CGPoint(x: plot.minX, y: plot.maxY + 5),
                                color: .tertiaryLabelColor)
            } else {
                drawCentered(label, at: CGPoint(x: x, y: plot.maxY + 5),
                             color: .tertiaryLabelColor)
            }
        }

        // Bottom rule
        NSColor.separatorColor.withAlphaComponent(0.8).setStroke()
        rule.lineWidth = 1
        rule.move(to: CGPoint(x: plot.minX, y: plot.maxY))
        rule.line(to: CGPoint(x: plot.maxX, y: plot.maxY))
        rule.stroke()
    }

    private func drawSeries(_ samples: [LoadSample],
                            value: (LoadSample) -> Double,
                            scaleMax: Double,
                            color: NSColor,
                            width: CGFloat = 1.6,
                            now: Date,
                            plot: CGRect) {
        let t0 = now.addingTimeInterval(-windowDuration)
        let path = NSBezierPath()
        path.lineWidth = width
        path.lineJoinStyle = .round
        path.lineCapStyle = .round

        var previous: LoadSample?
        for sample in samples where sample.time >= t0.addingTimeInterval(-60) {
            let point = self.point(time: sample.time, value: value(sample),
                                   scaleMax: scaleMax, plot: plot, t0: t0, now: now)
            if let previous, sample.time.timeIntervalSince(previous.time) <= gapLimit {
                path.line(to: point)
            } else {
                path.move(to: point)
            }
            previous = sample
        }
        color.setStroke()
        path.stroke()
    }

    /// Right-hand axis for the download rate, drawn outside the plot.
    private func drawNetAxis(in plot: CGRect, scale: Double) {
        for value in [0, scale / 2, scale] {
            let y = plot.maxY - plot.height * CGFloat(value / scale)
            drawLeftAligned(ByteRate.string(value),
                            at: CGPoint(x: plot.maxX + 6, y: y - 5),
                            color: .tertiaryLabelColor)
        }
    }

    private func drawLimits(in plot: CGRect) {
        let limits: [(Double, NSColor)] = [
            (cpuLimit * 100, .systemGreen),
            (gpuLimit, .systemRed)
        ]
        var drawn: Set<Double> = []
        for (limit, color) in limits {
            guard drawn.insert(limit).inserted else { continue }
            let y = plot.maxY - plot.height * CGFloat(limit) / 100
            let dash = NSBezierPath()
            dash.lineWidth = 1
            dash.setLineDash([4, 3], count: 2, phase: 0)
            color.withAlphaComponent(0.45).setStroke()
            dash.move(to: CGPoint(x: plot.minX, y: y))
            dash.line(to: CGPoint(x: plot.maxX, y: y))
            dash.stroke()

            drawRightAligned("limit \(Int(limit))%",
                             at: CGPoint(x: plot.maxX - 6, y: y - 11),
                             color: .secondaryLabelColor)
        }
    }

    private func drawEndpointDots(now: Date, netScale: Double, plot: CGRect) {
        let t0 = now.addingTimeInterval(-windowDuration)
        guard let last = samples.last else { return }
        let dots: [(Double, Double, NSColor)] = [
            (last.netDown, netScale, .systemBlue),
            (last.cpu * 100, 100, .systemGreen),
            (Double(last.gpu), 100, .systemRed)
        ]
        for (value, scale, color) in dots {
            let p = point(time: last.time, value: value, scaleMax: scale, plot: plot, t0: t0, now: now)
            let r: CGFloat = 2.5
            color.setFill()
            NSBezierPath(ovalIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)).fill()
        }
    }

    private func point(time: Date, value: Double, scaleMax: Double,
                       plot: CGRect, t0: Date, now: Date) -> CGPoint {
        let span = now.timeIntervalSince(t0)
        let fraction = span > 0 ? time.timeIntervalSince(t0) / span : 0
        let x = plot.minX + plot.width * CGFloat(min(max(fraction, 0), 1.2))
        let clamped = min(max(value, 0), scaleMax)
        let y = plot.maxY - plot.height * CGFloat(clamped / scaleMax)
        return CGPoint(x: x, y: y)
    }

    // MARK: Text helpers

    private func attributes(_ color: NSColor) -> [NSAttributedString.Key: Any] {
        [.font: axisFont, .foregroundColor: color]
    }

    private func drawLeftAligned(_ text: String, at point: CGPoint, color: NSColor) {
        NSAttributedString(string: text, attributes: attributes(color)).draw(at: point)
    }

    private func drawRightAligned(_ text: String, at point: CGPoint, color: NSColor) {
        let str = NSAttributedString(string: text, attributes: attributes(color))
        str.draw(at: CGPoint(x: point.x - str.size().width, y: point.y))
    }

    private func drawCentered(_ text: String, at point: CGPoint, color: NSColor) {
        let str = NSAttributedString(string: text, attributes: attributes(color))
        str.draw(at: CGPoint(x: point.x - str.size().width / 2, y: point.y))
    }

    private func drawCentered(_ text: String, in rect: CGRect, color: NSColor) {
        let str = NSAttributedString(string: text, attributes: attributes(color))
        let size = str.size()
        str.draw(at: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
    }
}

// MARK: - Window

/// A small resizable window showing the recent load history.
final class HistoryWindowController: NSWindowController, NSWindowDelegate {

    private let monitor: MonitorEngine
    private let chart = HistoryChartView()
    private let legend = NSTextField(labelWithString: "")
    private var refreshTimer: Timer?

    init(monitor: MonitorEngine) {
        self.monitor = monitor
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 340),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "LoadLight History"
        window.subtitle = "last \(Int(MonitorEngine.historyDuration / 60)) minutes"
        window.minSize = NSSize(width: 440, height: 260)
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        window.delegate = self
        setUpContent()
        refresh()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        refreshTimer?.invalidate()
    }

    /// Bring the window to the front and start live updates.
    func present() {
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        startTimer()
        refresh()
    }

    // MARK: Layout

    private func setUpContent() {
        guard let content = window?.contentView else { return }
        let inset: CGFloat = 14

        legend.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        legend.translatesAutoresizingMaskIntoConstraints = false
        chart.translatesAutoresizingMaskIntoConstraints = false

        content.addSubview(legend)
        content.addSubview(chart)

        NSLayoutConstraint.activate([
            legend.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: inset),
            legend.topAnchor.constraint(equalTo: content.topAnchor, constant: inset),
            legend.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -inset),
            chart.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: inset),
            chart.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -inset),
            chart.topAnchor.constraint(equalTo: legend.bottomAnchor, constant: 10),
            chart.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -inset)
        ])
    }

    // MARK: Updates

    private func startTimer() {
        guard refreshTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    private func stopTimer() {
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    private func refresh() {
        guard let window, window.isVisible else { return }
        let samples = monitor.samples
        chart.cpuLimit = monitor.cpuThreshold
        chart.gpuLimit = Double(monitor.gpuThreshold)
        chart.samples = samples
        let latest = samples.last
        updateLegend(cpu: latest?.cpu ?? monitor.cpuUsage,
                     gpu: latest?.gpu ?? monitor.gpuUsage,
                     net: latest?.netDown ?? monitor.downloadBytesPerSecond)
    }

    private func updateLegend(cpu: Double, gpu: Int, net: Double) {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        let text = NSMutableAttributedString()
        text.append(NSAttributedString(string: "● ", attributes: [
            .font: font, .foregroundColor: NSColor.systemGreen
        ]))
        text.append(NSAttributedString(string: String(format: "CPU %3d%%   ", Int((cpu * 100).rounded())),
                                       attributes: [.font: font, .foregroundColor: NSColor.labelColor]))
        text.append(NSAttributedString(string: "● ", attributes: [
            .font: font, .foregroundColor: NSColor.systemRed
        ]))
        text.append(NSAttributedString(string: String(format: "GPU %3d%%   ", gpu),
                                       attributes: [.font: font, .foregroundColor: NSColor.labelColor]))
        text.append(NSAttributedString(string: "● ", attributes: [
            .font: font, .foregroundColor: NSColor.systemBlue
        ]))
        text.append(NSAttributedString(string: "NET \(ByteRate.string(net))",
                                       attributes: [.font: font, .foregroundColor: NSColor.labelColor]))
        legend.attributedStringValue = text
    }

    // MARK: NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        stopTimer()
    }
}

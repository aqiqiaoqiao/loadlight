import Combine
import Foundation
import IOKit

/// One raw reading, kept for the history chart.
struct LoadSample {
    let time: Date
    let cpu: Double        // 0.0–1.0
    let gpu: Int           // 0–100
    let netDown: Double    // bytes per second
}

/// macOS memory-pressure level, matching the three states shown in
/// Activity Monitor. The kernel reports a bitmask: 1 normal, 2 warning,
/// 4 critical.
enum MemoryPressure {
    case normal
    case warning
    case critical

    init(kernelLevel: Int32) {
        switch kernelLevel {
        case 2, 3: self = .warning
        case 4...: self = .critical
        default:   self = .normal
        }
    }
}

/// Swap file usage reported by the kernel.
struct SwapUsage {
    let usedBytes: UInt64
    let totalBytes: UInt64
}

/// Physical memory usage. `usedBytes` excludes reclaimable file cache.
struct MemoryReading {
    let usedBytes: UInt64
    let totalBytes: UInt64
    let swap: SwapUsage?
    let pressure: MemoryPressure

    init(usedBytes: UInt64,
         totalBytes: UInt64,
         swap: SwapUsage? = nil,
         pressure: MemoryPressure = .normal) {
        self.usedBytes = usedBytes
        self.totalBytes = totalBytes
        self.swap = swap
        self.pressure = pressure
    }

    var fraction: Double {
        totalBytes > 0 ? Double(usedBytes) / Double(totalBytes) : 0
    }
}

/// Formats a byte rate for the tooltip, menu and chart axis.
enum ByteRate {
    private static let units = ["B/s", "KB/s", "MB/s", "GB/s"]

    static func string(_ bytesPerSecond: Double) -> String {
        var value = max(0, bytesPerSecond)
        var unit = 0
        while value >= 1024, unit < units.count - 1 {
            value /= 1024
            unit += 1
        }
        if unit == 0 { return String(format: "%.0f %@", value.rounded(), units[unit]) }
        if value < 10 { return String(format: "%.1f %@", value, units[unit]) }
        return String(format: "%.0f %@", value, units[unit])
    }
}

/// Polls CPU/GPU every 1.0 s with asymmetric debounce:
///   Green → Red: immediate, on the very next sample
///   Red → Green: 3 consecutive idle samples (~3 s)
final class MonitorEngine {

    let cpuThreshold: Double   // 0.0–1.0
    let gpuThreshold: Int      // 0–100
    let debounceCount: Int     // consecutive idle samples for red→green

    enum Light { case green, red }

    /// Fires on every tick with current light + raw readings.
    var onUpdate: ((Light, Double, Int, Double, MemoryReading) -> Void)?

    @Published private(set) var currentLight: Light = .green
    @Published private(set) var cpuUsage: Double = 0
    @Published private(set) var gpuUsage: Int = 0
    /// Latest download rate in bytes per second.
    @Published private(set) var downloadBytesPerSecond: Double = 0
    /// Latest physical-memory reading.
    @Published private(set) var memory = MemoryReading(usedBytes: 0,
                                                       totalBytes: ProcessInfo.processInfo.physicalMemory)

    /// Rolling history of raw readings (5 minutes). Main thread only.
    private(set) var samples: [LoadSample] = []
    static let historyDuration: TimeInterval = 5 * 60

    private var timer: DispatchSourceTimer?
    private var idleStreak = 0
    private var stable: Light = .green

    /// Fixed poll interval; transitions never change it.
    private static let pollInterval: TimeInterval = 1.0

    private var prevCPU: (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?
    private var gpuService: io_service_t = 0

    private var previousNetCounters: [String: UInt64] = [:]
    private var previousNetTime: CFTimeInterval?

    // MARK: - Init

    init(cpuThreshold: Double = 0.75,
         gpuThreshold: Int = 75,
         debounceCount: Int = 3) {
        self.cpuThreshold = cpuThreshold
        self.gpuThreshold = gpuThreshold
        self.debounceCount = debounceCount
    }

    deinit { stop() }

    // MARK: - Start / Stop

    func start() {
        gpuService = findGPU()
        scheduleTimer()
    }

    func stop() {
        timer?.cancel(); timer = nil
        if gpuService != 0 { IOObjectRelease(gpuService); gpuService = 0 }
    }

    // MARK: - Timer

    private func scheduleTimer() {
        timer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        t.schedule(deadline: .now(), repeating: Self.pollInterval)
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    // MARK: - Tick

    private func tick() {
        let cpu = sampleCPU()
        let gpu = sampleGPU()
        let net = sampleDownloadRate()
        let mem = sampleMemory()
        let busy = (cpu >= cpuThreshold) || (gpu >= gpuThreshold)

        let next: Light
        switch stable {
        case .green:
            if busy { next = .red; idleStreak = 0 }
            else    { next = .green }
        case .red:
            if busy { idleStreak = 0; next = .red }
            else {
                idleStreak += 1
                if idleStreak >= debounceCount { next = .green; idleStreak = 0 }
                else                            { next = .red }
            }
        }

        stable = next
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.cpuUsage = cpu; self.gpuUsage = gpu; self.currentLight = next
            self.downloadBytesPerSecond = net
            self.memory = mem
            self.record(cpu: cpu, gpu: gpu, net: net)
            self.onUpdate?(next, cpu, gpu, net, mem)
        }
    }

    /// Appends one reading and drops anything older than `historyDuration`.
    /// Called on the main queue, so `samples` can be read without locking.
    private func record(cpu: Double, gpu: Int, net: Double) {
        let now = Date()
        samples.append(LoadSample(time: now, cpu: cpu, gpu: gpu, netDown: net))
        let cutoff = now.addingTimeInterval(-Self.historyDuration)
        if let firstFresh = samples.firstIndex(where: { $0.time >= cutoff }), firstFresh > 0 {
            samples.removeFirst(firstFresh)
        }
    }

    // MARK: - Network (downlink)

    /// Receive rate in bytes per second, from per-interface byte counters.
    /// Only physical interfaces are counted (en*, pdp_ip*) so VPN/utun traffic
    /// is not double counted. Some drivers expose 32-bit counters, so each
    /// delta is computed modulo 2^32 and implausible jumps (interface reset)
    /// are dropped instead of showing a 4 GB spike.
    private func sampleDownloadRate() -> Double {
        let now = ProcessInfo.processInfo.systemUptime
        let counters = Self.receivedBytesByInterface()
        defer {
            previousNetCounters = counters
            previousNetTime = now
        }
        guard let last = previousNetTime else { return 0 }
        let elapsed = now - last
        guard elapsed > 0.1 else { return 0 }

        var received: UInt64 = 0
        for (name, bytes) in counters {
            guard let previous = previousNetCounters[name] else { continue }
            let delta = bytes >= previous
                ? bytes - previous
                : (bytes &+ 0x1_0000_0000) &- previous
            if delta < 2_000_000_000 { received &+= delta }
        }
        return Double(received) / elapsed
    }

    /// Bytes received since boot for each physical interface.
    private static func receivedBytesByInterface() -> [String: UInt64] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&mib, u_int(mib.count), nil, &length, nil, 0) == 0, length > 0 else { return [:] }
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, u_int(mib.count), &buffer, &length, nil, 0) == 0 else { return [:] }

        var counters: [String: UInt64] = [:]
        var offset = 0
        buffer.withUnsafeBytes { raw in
            while offset + MemoryLayout<if_msghdr2>.size <= length {
                let header = raw.baseAddress!.advanced(by: offset)
                    .assumingMemoryBound(to: if_msghdr2.self).pointee
                if Int32(header.ifm_type) == RTM_IFINFO2,
                   let name = interfaceName(header.ifm_index),
                   name.hasPrefix("en") || name.hasPrefix("pdp_ip") {
                    counters[name] = header.ifm_data.ifi_ibytes
                }
                guard header.ifm_msglen > 0 else { break }
                offset += Int(header.ifm_msglen)
            }
        }
        return counters
    }

    private static func interfaceName(_ index: UInt16) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
        guard if_indextoname(UInt32(index), &buffer) != nil else { return nil }
        return String(cString: buffer)
    }

    // MARK: - Memory

    /// Physical RAM in use, using Activity Monitor's definition:
    /// (internal − purgeable) + wired + compressed pages. Inactive file cache
    /// and free pages are reclaimable, so they are not counted.
    private func sampleMemory() -> MemoryReading {
        let total = ProcessInfo.processInfo.physicalMemory
        let swap = sampleSwapUsage()
        let pressure = sampleMemoryPressure()
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else {
            return MemoryReading(usedBytes: 0, totalBytes: total,
                                 swap: swap, pressure: pressure)
        }

        var pageSize: vm_size_t = 0
        guard host_page_size(mach_host_self(), &pageSize) == KERN_SUCCESS, pageSize > 0 else {
            return MemoryReading(usedBytes: 0, totalBytes: total,
                                 swap: swap, pressure: pressure)
        }

        let anonymous = UInt64(stats.internal_page_count)
        let purgeable = UInt64(stats.purgeable_count)
        let appPages = anonymous > purgeable ? anonymous - purgeable : 0
        let usedPages = appPages
            + UInt64(stats.wire_count)
            + UInt64(stats.compressor_page_count)
        let used = min(usedPages * UInt64(pageSize), total)
        return MemoryReading(usedBytes: used, totalBytes: total,
                             swap: swap, pressure: pressure)
    }

    /// Used/total swap reported by `vm.swapusage`.
    private func sampleSwapUsage() -> SwapUsage? {
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 else { return nil }
        return SwapUsage(usedBytes: UInt64(swap.xsu_used),
                         totalBytes: UInt64(swap.xsu_total))
    }

    /// Kernel memory-pressure state, the same signal Activity Monitor uses
    /// for the yellow/red sections of its Memory Pressure graph.
    private func sampleMemoryPressure() -> MemoryPressure {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level",
                           &level, &size, nil, 0) == 0 else { return .normal }
        return MemoryPressure(kernelLevel: level)
    }

    // MARK: - CPU

    private func sampleCPU() -> Double {
        let count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        var size = count
        var info = host_cpu_load_info()
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &size)
            }
        }
        guard ok == KERN_SUCCESS else { return 0 }
        let cur = (user: UInt64(info.cpu_ticks.0), system: UInt64(info.cpu_ticks.1),
                   idle: UInt64(info.cpu_ticks.2), nice: UInt64(info.cpu_ticks.3))
        defer { prevCPU = cur }
        guard let p = prevCPU else { return 0 }
        let du = cur.user - p.user, ds = cur.system - p.system
        let di = cur.idle - p.idle, dn = cur.nice - p.nice
        let total = du + ds + di + dn
        return total > 0 ? Double(du + ds + dn) / Double(total) : 0
    }

    // MARK: - GPU

    private func findGPU() -> io_service_t {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &it) == KERN_SUCCESS else { return 0 }
        defer { IOObjectRelease(it) }
        var best: io_service_t = 0, bestPri = -1
        var svc = IOIteratorNext(it)
        while svc != 0 {
            if let c = retainIfHasUtil(svc) {
                let pri = isAGX(svc) ? 10 : 1
                if pri > bestPri { if best != 0 { IOObjectRelease(best) }; best = c; bestPri = pri }
                else { IOObjectRelease(c) }
            }
            IOObjectRelease(svc); svc = IOIteratorNext(it)
        }
        return best
    }

    private func retainIfHasUtil(_ svc: io_service_t) -> io_service_t? {
        var p: Unmanaged<CFMutableDictionary>? = nil
        guard IORegistryEntryCreateCFProperties(svc, &p, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let d = p?.takeRetainedValue() as? [String: Any],
              let s = d["PerformanceStatistics"] as? [String: Any],
              s["Device Utilization %"] is Int else { return nil }
        IOObjectRetain(svc); return svc
    }

    private func isAGX(_ svc: io_service_t) -> Bool {
        var p: Unmanaged<CFMutableDictionary>? = nil
        guard IORegistryEntryCreateCFProperties(svc, &p, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let d = p?.takeRetainedValue() as? [String: Any],
              let c = d["IOClass"] as? String else { return false }
        return c.hasPrefix("AGX")
    }

    private func sampleGPU() -> Int {
        guard gpuService != 0 else { return 0 }
        var p: Unmanaged<CFMutableDictionary>? = nil
        guard IORegistryEntryCreateCFProperties(gpuService, &p, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let d = p?.takeRetainedValue() as? [String: Any],
              let s = d["PerformanceStatistics"] as? [String: Any],
              let v = s["Device Utilization %"] as? Int else { return 0 }
        return v
    }
}

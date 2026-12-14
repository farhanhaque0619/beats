import AppKit
import Darwin
import Foundation
import IOKit
import IOKit.ps

struct FanReading: Equatable, Identifiable {
    let id: Int
    let rpm: Double
    let minimum: Double
    let maximum: Double

    var fraction: Double {
        guard maximum > minimum else { return 0 }
        return min(max((rpm - minimum) / (maximum - minimum), 0), 1)
    }
}

struct BatteryHealth: Equatable {
    var percent: Int
    var isCharging: Bool
    var onAC: Bool
    var minutesRemaining: Int?
    var healthPercent: Int?
    var cycleCount: Int?
    var temperature: Double?
    /// Watts flowing in (positive, charging) or out (negative).
    var power: Double?
    var adapterWatts: Int?
}

struct ProcessUsage: Equatable, Identifiable {
    let id: String
    let name: String
    let bundlePath: String?
    let cpu: Double
    let memory: UInt64
}

enum MemoryPressure: Int {
    case normal = 1, warning = 2, critical = 4

    var title: String {
        switch self {
        case .normal: "Normal"
        case .warning: "Elevated"
        case .critical: "High"
        }
    }
}

struct SystemSnapshot: Equatable {
    var cpu: Double = 0
    var cpuUser: Double = 0
    var cpuSystem: Double = 0
    var cores: [Double] = []
    var gpu: Double?
    var memoryUsed: UInt64 = 0
    var memoryTotal: UInt64 = ProcessInfo.processInfo.physicalMemory
    var memoryApp: UInt64 = 0
    var memoryWired: UInt64 = 0
    var memoryCompressed: UInt64 = 0
    var swapUsed: UInt64 = 0
    var pressure: MemoryPressure = .normal
    var cpuTemperature: Double?
    var performanceCoreTemperature: Double?
    var efficiencyCoreTemperature: Double?
    var hottestCoreTemperature: Double?
    var gpuTemperature: Double?
    var fans: [FanReading] = []
    var hasFans = true
    var systemPower: Double?
    var networkDown: Double = 0
    var networkUp: Double = 0
    var diskRead: Double = 0
    var diskWrite: Double = 0
    var diskFree: Int64?
    var diskTotal: Int64?
    var battery: BatteryHealth?
    var thermal: ProcessInfo.ThermalState = .nominal
    var topProcesses: [ProcessUsage] = []
    var uptime: TimeInterval = ProcessInfo.processInfo.systemUptime

    var memoryFraction: Double { memoryTotal > 0 ? Double(memoryUsed) / Double(memoryTotal) : 0 }
}

/// One topic on the Performance page, each with its own detail view.
enum Metric: String, CaseIterable, Identifiable, Hashable {
    case cpu, gpu, memory, temperature, power, network, storage, apps

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cpu: "Processor"
        case .gpu: "Graphics"
        case .memory: "Memory"
        case .temperature: "Heat & Fans"
        case .power: "Battery & Power"
        case .network: "Network"
        case .storage: "Storage"
        case .apps: "Busiest Apps"
        }
    }

    var symbol: String {
        switch self {
        case .cpu: "cpu"
        case .gpu: "square.stack.3d.up"
        case .memory: "memorychip"
        case .temperature: "thermometer.medium"
        case .power: "bolt"
        case .network: "network"
        case .storage: "internaldrive"
        case .apps: "list.number"
        }
    }
}

/// Static facts about this Mac, read once.
struct MachineInfo {
    let chip: String
    let model: String
    let performanceCores: Int?
    let efficiencyCores: Int?
    let logicalCores: Int
    let memory: UInt64
    let osVersion: String

    static let current: MachineInfo = {
        let chip = Sysctl.string("machdep.cpu.brand_string") ?? "Mac"
        let model = Sysctl.string("hw.model") ?? ""
        let levels = Sysctl.int("hw.nperflevels") ?? 0
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return MachineInfo(
            chip: chip,
            model: model,
            performanceCores: levels > 1 ? Sysctl.int("hw.perflevel0.logicalcpu") : nil,
            efficiencyCores: levels > 1 ? Sysctl.int("hw.perflevel1.logicalcpu") : nil,
            logicalCores: ProcessInfo.processInfo.activeProcessorCount,
            memory: ProcessInfo.processInfo.physicalMemory,
            osVersion: "macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        )
    }()
}

enum Sysctl {
    static func string(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }

    static func int(_ name: String) -> Int? {
        var value: Int64 = 0
        var size = MemoryLayout<Int64>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return size == 4 ? Int(Int32(truncatingIfNeeded: value)) : Int(value)
    }
}

/// Samples CPU, GPU, memory, sensors, battery, network and disk on a background queue.
///
/// It stays passive: it only runs while one of Overdrive's windows is actually on screen
/// (not closed, minimised, covered or on another Space), reads slow-moving values less often
/// than fast ones, and lets macOS line its timer up with other wake-ups. The only thing that
/// runs unattended is the optional menu bar readout, which reads just the CPU and chip
/// temperature, and does so slowly.
@MainActor
final class SystemMonitor: ObservableObject {
    /// Seconds between readings while a window is open.
    static let interval: TimeInterval = 3
    /// Three minutes of history at that pace.
    static let historyLength = 60

    /// How much a screen wants measured.
    enum Need: Int, Comparable {
        /// CPU and chip temperature only, for the menu bar readout.
        case glance
        /// Everything on the Overview and the menu bar panel.
        case full
        /// Plus the busiest apps and disk activity, for the Performance page.
        case detailed

        static func < (a: Need, b: Need) -> Bool { a.rawValue < b.rawValue }
    }

    @Published private(set) var snapshot = SystemSnapshot()
    @Published private(set) var cpuHistory: [Double] = []
    @Published private(set) var gpuHistory: [Double] = []
    @Published private(set) var memoryHistory: [Double] = []
    @Published private(set) var temperatureHistory: [Double] = []
    @Published private(set) var downloadHistory: [Double] = []
    /// The detail page open on the Performance page, if any. Other screens set this to jump
    /// straight to a metric.
    @Published var focusedMetric: Metric?

    let machine = MachineInfo.current

    private var clients: [String: Need] = [:]
    private var timer: Timer?
    private var activeNeed: Need?
    private var activeInterval: TimeInterval = 0
    private let sampler = Sampler()
    private let queue = DispatchQueue(label: "overdrive.system-monitor", qos: .utility)
    private var sampling = false
    private var lastSampled: TimeInterval = 0

    init() {
        Presence.onChange { [weak self] in self?.reschedule() }
        let center = NotificationCenter.default
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, PowerSource.didChange, AppMode.didChange] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reschedule() }
            }
        }
        PowerSource.startNotifications()
    }

    /// Asks for readings on behalf of `client` until `stop` is called with the same name.
    func start(_ client: String, _ need: Need = .full) {
        clients[client] = need
        reschedule()
    }

    func stop(_ client: String) {
        clients[client] = nil
        reschedule()
    }

    /// Starts, slows, speeds up or stops the timer to match who is looking right now.
    private func reschedule() {
        // The menu bar readout is always on screen. Everything else needs a visible window.
        // In Equalizer Only nothing is read at all, whoever asks.
        let looking = Presence.isLooking
        guard !AppMode.isEqualizerOnly, let need = clients.values.filter({ $0 == .glance || looking }).max() else {
            timer?.invalidate()
            timer = nil
            activeNeed = nil
            return
        }
        let interval = Self.pace(for: need)
        if timer != nil, activeNeed == need, activeInterval == interval { return }

        let wasIdle = timer == nil
        let wantsMore = activeNeed.map { need > $0 } ?? true
        timer?.invalidate()
        activeNeed = need
        activeInterval = interval
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = interval * 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        if wasIdle || wantsMore { begin() }
    }

    private static func pace(for need: Need) -> TimeInterval {
        guard need == .glance else { return Self.interval }
        if ProcessInfo.processInfo.isLowPowerModeEnabled { return 20 }
        return PowerSource.current()?.onAC == false ? 10 : 5
    }

    /// The first reading after a pause. Rates are measured between two readings, so after a
    /// gap the first one only sets the starting point and the real one follows a second later.
    private func begin() {
        let gap = ProcessInfo.processInfo.systemUptime - lastSampled
        guard gap > 10 else {
            sample()
            return
        }
        if gap > 30 {
            cpuHistory = []
            gpuHistory = []
            memoryHistory = []
            temperatureHistory = []
            downloadHistory = []
        }
        sample(publishing: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            MainActor.assumeIsolated { self?.sample() }
        }
    }

    private func tick() {
        // A safety net in case a window vanished without telling anyone.
        if activeNeed != .glance, !Presence.isLooking {
            reschedule()
            return
        }
        sample()
    }

    private func sample(publishing: Bool = true) {
        guard !sampling, let need = activeNeed else { return }
        sampling = true
        lastSampled = ProcessInfo.processInfo.systemUptime
        let sampler = self.sampler
        queue.async {
            let snapshot = sampler.sample(need)
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.sampling = false
                    if publishing { self.publish(snapshot, need: need) }
                }
            }
        }
    }

    private func publish(_ new: SystemSnapshot, need: Need) {
        snapshot = new
        // The charts only fill while a window is open; the menu bar readout doesn't need them.
        guard need != .glance else { return }
        append(new.cpu, to: &cpuHistory)
        append(new.gpu ?? 0, to: &gpuHistory)
        append(new.memoryFraction, to: &memoryHistory)
        if let temperature = new.cpuTemperature { append(temperature, to: &temperatureHistory) }
        append(new.networkDown, to: &downloadHistory)
    }

    private func append(_ value: Double, to history: inout [Double]) {
        history.append(value)
        if history.count > Self.historyLength { history.removeFirst(history.count - Self.historyLength) }
    }
}

/// Does the actual reading. Only ever used from the monitor's serial queue.
private final class Sampler {
    private let host = mach_host_self()
    private let pageSize = UInt64(getpagesize())
    private var previousCores: [(busy: UInt64, total: UInt64, user: UInt64, system: UInt64)] = []
    private var previousCoreTime: TimeInterval = 0
    private var previousNetwork: (down: UInt64, up: UInt64, time: TimeInterval)?
    private var previousDisk: (read: UInt64, write: UInt64, time: TimeInterval)?
    private var previousProcesses: [pid_t: UInt64] = [:]
    /// Which app each process belongs to. Looking this up is the expensive part, so it's
    /// done once per process and only for the busiest few.
    private var identities: [pid_t: (key: String, name: String, path: String?)] = [:]
    private var previousProcessTime: TimeInterval = 0
    /// The temperature keys this Mac actually has, found on the first sample.
    private var temperatureKeys: TemperatureKeys?
    /// The last reading. Values that change slowly are carried over between readings.
    private var last = SystemSnapshot()
    private var readAt: [String: TimeInterval] = [:]
    private let ticksToSeconds: Double = {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        return Double(timebase.numer) / Double(timebase.denom) / 1_000_000_000
    }()

    /// A rate measured across a gap longer than this would be an average over the pause,
    /// not what is happening now, so the reading is skipped and the next one counts.
    private static let longestGap: TimeInterval = 45

    func sample(_ need: SystemMonitor.Need) -> SystemSnapshot {
        let now = ProcessInfo.processInfo.systemUptime
        var snapshot = last
        snapshot.uptime = now
        snapshot.thermal = ProcessInfo.processInfo.thermalState
        readCPU(into: &snapshot, now: now)
        guard need != .glance else {
            readSensors(into: &snapshot, everything: false)
            last = snapshot
            return snapshot
        }

        // Fast-moving values every time; slow ones only when they're due.
        readMemory(into: &snapshot)
        snapshot.gpu = readGPU()
        readNetwork(into: &snapshot)
        if due("sensors", every: 6, now) { readSensors(into: &snapshot, everything: true) }
        if due("battery", every: 15, now) { snapshot.battery = readBattery() }
        if due("space", every: 60, now),
           let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]) {
            snapshot.diskFree = values.volumeAvailableCapacityForImportantUsage
            snapshot.diskTotal = values.volumeTotalCapacity.map(Int64.init)
        }
        if need == .detailed {
            readDisk(into: &snapshot)
            snapshot.topProcesses = readProcesses()
        }
        last = snapshot
        return snapshot
    }

    private func due(_ key: String, every seconds: TimeInterval, _ now: TimeInterval) -> Bool {
        if let last = readAt[key], now - last < seconds - 0.5 { return false }
        readAt[key] = now
        return true
    }

    // MARK: CPU

    private func readCPU(into snapshot: inout SystemSnapshot, now: TimeInterval) {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS, let info else { return }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }

        var current: [(busy: UInt64, total: UInt64, user: UInt64, system: UInt64)] = []
        for core in 0..<Int(count) {
            let base = core * Int(CPU_STATE_MAX)
            let user = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]))
            let system = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]))
            let idle = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]))
            let nice = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)]))
            current.append((user + system + nice, user + system + nice + idle, user + nice, system))
        }

        if previousCores.count == current.count, now - previousCoreTime < Self.longestGap {
            var busy: UInt64 = 0, total: UInt64 = 0, user: UInt64 = 0, system: UInt64 = 0
            snapshot.cores = zip(current, previousCores).map { now, before in
                let coreBusy = now.busy &- before.busy
                let coreTotal = now.total &- before.total
                busy += coreBusy
                total += coreTotal
                user += now.user &- before.user
                system += now.system &- before.system
                return coreTotal > 0 ? min(Double(coreBusy) / Double(coreTotal), 1) : 0
            }
            if total > 0 {
                snapshot.cpu = min(Double(busy) / Double(total), 1)
                snapshot.cpuUser = Double(user) / Double(total)
                snapshot.cpuSystem = Double(system) / Double(total)
            }
        } else if snapshot.cores.count != current.count {
            snapshot.cores = Array(repeating: 0, count: current.count)
        }
        previousCores = current
        previousCoreTime = now
    }

    // MARK: Memory

    private func readMemory(into snapshot: inout SystemSnapshot) {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return }
        // Matches Activity Monitor: Memory Used = App Memory + Wired + Compressed.
        let app = UInt64(stats.internal_page_count &- stats.purgeable_count) * pageSize
        let wired = UInt64(stats.wire_count) * pageSize
        let compressed = UInt64(stats.compressor_page_count) * pageSize
        snapshot.memoryApp = app
        snapshot.memoryWired = wired
        snapshot.memoryCompressed = compressed
        snapshot.memoryUsed = min(app + wired + compressed, snapshot.memoryTotal)

        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 {
            snapshot.swapUsed = swap.xsu_used
        }
        if let level = Sysctl.int("kern.memorystatus_vm_pressure_level"), let pressure = MemoryPressure(rawValue: level) {
            snapshot.pressure = pressure
        }
    }

    // MARK: GPU

    private func readGPU() -> Double? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == kIOReturnSuccess else { return nil }
        defer { IOObjectRelease(iterator) }
        var best: Double?
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            guard let property = IORegistryEntryCreateCFProperty(entry, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue(),
                  let stats = property as? [String: Any] else { continue }
            let value = (stats["Device Utilization %"] as? NSNumber) ?? (stats["GPU Activity(%)"] as? NSNumber)
            if let value { best = max(best ?? 0, value.doubleValue / 100) }
        }
        return best.map { min(max($0, 0), 1) }
    }

    // MARK: Sensors

    /// Chip temperatures, and with `everything` also graphics temperature, power and fans.
    private func readSensors(into snapshot: inout SystemSnapshot, everything: Bool) {
        let smc = SMC.shared
        var cpuTemperature: Double?
        if smc.isAvailable {
            let keys = resolvedTemperatureKeys(smc)
            func readings(_ list: [String]) -> [Double] {
                list.compactMap { smc.value($0) }.filter { Self.plausible($0) }
            }
            let performance = readings(keys.performanceCores)
            let efficiency = readings(keys.efficiencyCores)
            snapshot.performanceCoreTemperature = Self.average(performance)
            snapshot.efficiencyCoreTemperature = Self.average(efficiency)
            cpuTemperature = Self.average(performance + efficiency)
            snapshot.hottestCoreTemperature = (performance + efficiency).max()

            if everything {
                snapshot.gpuTemperature = Self.average(readings(keys.gpu))
                let power = smc.value(SMCKeys.systemPower)
                snapshot.systemPower = power.flatMap { $0 > 0.1 && $0 < 500 ? $0 : nil }

                let fanCount = Int(smc.value(SMCKeys.fanCount) ?? 0)
                snapshot.hasFans = fanCount > 0
                snapshot.fans = (0..<min(fanCount, 4)).compactMap { index in
                    guard let rpm = smc.value(SMCKeys.fanActual(index)) else { return nil }
                    return FanReading(
                        id: index,
                        rpm: max(rpm, 0),
                        minimum: smc.value(SMCKeys.fanMinimum(index)) ?? 0,
                        maximum: smc.value(SMCKeys.fanMaximum(index)) ?? 0
                    )
                }
            }
        }
        snapshot.cpuTemperature = cpuTemperature ?? HIDSensors.shared.chipTemperature()
    }

    /// Keeps only the keys that answer with a real temperature on this Mac.
    private func resolvedTemperatureKeys(_ smc: SMC) -> TemperatureKeys {
        if let temperatureKeys { return temperatureKeys }
        func present(_ list: [String]) -> [String] { list.filter { Self.plausible(smc.value($0)) } }
        func resolve(_ keys: TemperatureKeys) -> TemperatureKeys {
            TemperatureKeys(
                performanceCores: present(keys.performanceCores),
                efficiencyCores: present(keys.efficiencyCores),
                gpu: present(keys.gpu)
            )
        }
        var keys = TemperatureKeys.forChip(ChipFamily.current).map(resolve) ?? resolve(.fallback)
        if keys.cpu.isEmpty { keys = resolve(.fallback) }
        temperatureKeys = keys
        return keys
    }

    private static func plausible(_ value: Double?) -> Bool {
        guard let value else { return false }
        return value > 10 && value < 115
    }

    private static func average(_ values: [Double]?) -> Double? {
        guard let values, !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }

    // MARK: Battery

    private func readBattery() -> BatteryHealth? {
        guard let reading = BatteryReader.read() else { return nil }
        var health = BatteryHealth(
            percent: reading.percent,
            isCharging: reading.isCharging,
            onAC: reading.onAC,
            minutesRemaining: reading.minutesRemaining
        )
        health.healthPercent = reading.healthPercent
        health.cycleCount = reading.cycleCount
        health.temperature = reading.temperature
        if let watts = reading.watts, abs(watts) > 0.05 { health.power = watts }
        health.adapterWatts = reading.adapterWatts
        return health
    }

    // MARK: Network and disk

    private func readNetwork(into snapshot: inout SystemSnapshot) {
        // The routing table's interface list has 64-bit byte counters for every interface.
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &length, nil, 0) == 0, length > 0 else { return }
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, UInt32(mib.count), &buffer, &length, nil, 0) == 0 else { return }

        var down: UInt64 = 0
        var up: UInt64 = 0
        buffer.withUnsafeBytes { raw in
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= length {
                let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                let messageLength = Int(header.ifm_msglen)
                guard messageLength > 0 else { break }
                if header.ifm_type == 0x12 /* RTM_IFINFO2 */, offset + MemoryLayout<if_msghdr2>.size <= length {
                    let info = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    if if_indextoname(UInt32(info.ifm_index), &name) != nil {
                        let interface = String(cString: name)
                        // Wi-Fi and Ethernet only, so VPN tunnels don't count traffic twice.
                        if interface.hasPrefix("en") {
                            down += info.ifm_data.ifi_ibytes
                            up += info.ifm_data.ifi_obytes
                        }
                    }
                }
                offset += messageLength
            }
        }

        let now = ProcessInfo.processInfo.systemUptime
        if let previous = previousNetwork, now > previous.time, now - previous.time < Self.longestGap,
           down >= previous.down, up >= previous.up {
            snapshot.networkDown = Double(down - previous.down) / (now - previous.time)
            snapshot.networkUp = Double(up - previous.up) / (now - previous.time)
        } else {
            snapshot.networkDown = 0
            snapshot.networkUp = 0
        }
        previousNetwork = (down, up, now)
    }

    private func readDisk(into snapshot: inout SystemSnapshot) {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator) == kIOReturnSuccess else { return }
        defer { IOObjectRelease(iterator) }
        var read: UInt64 = 0
        var write: UInt64 = 0
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            guard let property = IORegistryEntryCreateCFProperty(entry, "Statistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue(),
                  let stats = property as? [String: Any] else { continue }
            read += (stats["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
            write += (stats["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
        }
        let now = ProcessInfo.processInfo.systemUptime
        if let previous = previousDisk, now > previous.time, now - previous.time < Self.longestGap,
           read >= previous.read, write >= previous.write {
            snapshot.diskRead = Double(read - previous.read) / (now - previous.time)
            snapshot.diskWrite = Double(write - previous.write) / (now - previous.time)
        } else {
            snapshot.diskRead = 0
            snapshot.diskWrite = 0
        }
        previousDisk = (read, write, now)
    }

    // MARK: Processes

    /// The apps using the most CPU right now, with helper processes counted under their app.
    private func readProcesses() -> [ProcessUsage] {
        let capacity = Int(proc_listallpids(nil, 0)) + 64
        guard capacity > 64 else { return [] }
        var pids = [pid_t](repeating: 0, count: capacity)
        let found = Int(proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.size)))
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now - previousProcessTime
        var times: [pid_t: UInt64] = [:]
        var busy: [(pid: pid_t, cpu: Double, memory: UInt64)] = []

        // Reading usage for every process is a cheap system call each.
        for pid in pids.prefix(max(found, 0)) where pid > 0 {
            var info = rusage_info_v2()
            let result = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
                }
            }
            guard result == 0 else { continue }
            let total = info.ri_user_time &+ info.ri_system_time
            times[pid] = total
            guard previousProcessTime > 0, elapsed > 0, elapsed < Self.longestGap, let before = previousProcesses[pid], total > before else { continue }
            busy.append((pid, Double(total - before) * ticksToSeconds / elapsed, info.ri_phys_footprint))
        }
        previousProcesses = times
        previousProcessTime = now
        identities = identities.filter { times[$0.key] != nil }

        // Only the busiest processes are matched to their apps.
        var usage: [String: (name: String, path: String?, cpu: Double, memory: UInt64)] = [:]
        for process in busy.sorted(by: { $0.cpu > $1.cpu }).prefix(24) {
            let identity = identities[process.pid] ?? AppIdentity.resolve(pid: process.pid)
            identities[process.pid] = identity
            var entry = usage[identity.key] ?? (identity.name, identity.path, 0, 0)
            entry.cpu += process.cpu
            entry.memory += process.memory
            usage[identity.key] = entry
        }

        return usage
            .map { ProcessUsage(id: $0.key, name: $0.value.name, bundlePath: $0.value.path, cpu: $0.value.cpu, memory: $0.value.memory) }
            .filter { $0.cpu >= 0.005 }
            .sorted { $0.cpu > $1.cpu }
            .prefix(6)
            .map { $0 }
    }
}

/// Works out which app a process belongs to: the outermost `.app` bundle in its path,
/// so browser and Electron helpers count toward the app you see.
enum AppIdentity {
    static func resolve(pid: pid_t) -> (key: String, name: String, path: String?) {
        if let url = NSRunningApplication(processIdentifier: pid)?.bundleURL ?? executableURL(pid) {
            let components = url.pathComponents
            if let index = components.firstIndex(where: { $0.hasSuffix(".app") }) {
                let appPath = NSString.path(withComponents: Array(components[...index]))
                let name = FileManager.default.displayName(atPath: appPath).replacingOccurrences(of: ".app", with: "")
                return (appPath, name, appPath)
            }
        }
        var buffer = [CChar](repeating: 0, count: 256)
        proc_name(pid, &buffer, UInt32(buffer.count))
        let name = String(cString: buffer)
        return ("pid:\(name)", name.isEmpty ? "Process \(pid)" : name, nil)
    }

    private static func executableURL(_ pid: pid_t) -> URL? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return URL(fileURLWithPath: String(cString: buffer))
    }
}

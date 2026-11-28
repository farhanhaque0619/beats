import Darwin
import Foundation

/// How much energy one app or agent used between two readings.
struct OwnerEnergy {
    var owner: ProcessOwner
    var joules: Double
    /// The same energy split by process name, largest first when shown.
    var processes: [String: Double]
}

/// Everything measured between two readings.
struct EnergyInterval {
    /// Seconds the Mac was awake between the two readings.
    var seconds: Double
    /// Energy by owner key.
    var owners: [String: OwnerEnergy]
    /// False when this chip doesn't count energy per process and processor time was used instead.
    var isMeasured: Bool
}

/// One reading: the battery now, and what ran since the reading before.
struct EnergySample {
    var battery: BatteryReading?
    /// Watts the whole Mac is drawing according to the power controller. Works on the charger too.
    var systemWatts: Double?
    /// Watts the processor is drawing, where the power controller reports it (Intel Macs).
    var processorWatts: Double?
    var interval: EnergyInterval?
    var date: Date
}

/// Reads how much energy every process has used, and groups it by app and agent.
///
/// macOS keeps a running total of the energy each process has used (on Apple silicon, in
/// billionths of a joule). Two readings and a subtraction give the energy used in between,
/// however far apart the readings are, so nothing has to be watched continuously: once a
/// minute in the background is as accurate as once a second.
///
/// Only ever used from the battery model's serial queue.
final class EnergySampler {
    private struct Counters {
        var start: UInt64
        var energy: UInt64
        var processorTime: UInt64
    }

    private let catalog = ProcessCatalog()
    private var previous: [pid_t: Counters] = [:]
    private var previousTicks: UInt64 = 0
    private let ticksToSeconds: Double = {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        return Double(timebase.numer) / Double(timebase.denom) / 1_000_000_000
    }()

    /// Identities are looked up for the processes that used the most, until this share of
    /// the energy is covered. The long tail of tiny users is added together as "other".
    private static let coverage = 0.995
    private static let mostProcessesNamed = 120

    func sample() -> EnergySample {
        let now = mach_absolute_time()
        let counters = readCounters()
        var interval: EnergyInterval?
        if previousTicks > 0, now > previousTicks {
            interval = difference(from: previous, to: counters, since: previousTicks, now: now)
        }
        previous = counters
        previousTicks = now
        catalog.prune(keeping: Set(counters.keys))

        let smc = SMC.shared
        let system = smc.isAvailable ? smc.value(SMCKeys.systemPower) : nil
        let processor = smc.isAvailable ? (smc.value("PCPT") ?? smc.value("PCPC")) : nil
        return EnergySample(
            battery: BatteryReader.read(),
            systemWatts: system.flatMap { $0 > 0.1 && $0 < 500 ? $0 : nil },
            processorWatts: processor.flatMap { $0 > 0.1 && $0 < 500 ? $0 : nil },
            interval: interval,
            date: Date()
        )
    }

    /// Every process ID that counts toward `ownerKey` right now, including quiet ones.
    /// `rootsOnly` keeps just the app or agent itself, leaving out things it started.
    func processIDs(ownedBy ownerKey: String, rootsOnly: Bool = false) -> [pid_t] {
        var matches: [pid_t] = []
        for (pid, counter) in readCounters() {
            let resolved = catalog.resolve(pid: pid, start: counter.start)
            if resolved.owner.key == ownerKey, !rootsOnly || resolved.isRoot { matches.append(pid) }
        }
        return matches.sorted()
    }

    // MARK: - Reading

    /// The running totals for every process the user owns. System processes can't be read
    /// without administrator rights; their energy ends up in "screen and system".
    private func readCounters() -> [pid_t: Counters] {
        let capacity = Int(proc_listallpids(nil, 0)) + 64
        guard capacity > 64 else { return [:] }
        var pids = [pid_t](repeating: 0, count: capacity)
        let found = Int(proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.size)))
        var result: [pid_t: Counters] = [:]
        result.reserveCapacity(max(found, 0))
        for pid in pids.prefix(max(found, 0)) where pid > 0 {
            var info = rusage_info_v6()
            let status = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V6, $0)
                }
            }
            guard status == 0 else { continue }
            result[pid] = Counters(
                start: info.ri_proc_start_abstime,
                energy: info.ri_energy_nj,
                processorTime: info.ri_user_time &+ info.ri_system_time
            )
        }
        return result
    }

    private func difference(
        from before: [pid_t: Counters], to after: [pid_t: Counters], since: UInt64, now: UInt64
    ) -> EnergyInterval {
        var used: [(pid: pid_t, start: UInt64, energy: UInt64, time: UInt64)] = []
        var totalEnergy: UInt64 = 0
        var totalTime: UInt64 = 0
        for (pid, counter) in after {
            var energy: UInt64 = 0
            var time: UInt64 = 0
            if let old = before[pid], old.start == counter.start {
                energy = counter.energy >= old.energy ? counter.energy - old.energy : 0
                time = counter.processorTime >= old.processorTime ? counter.processorTime - old.processorTime : 0
            } else if counter.start >= since {
                // Started after the last reading, so everything it has used counts.
                energy = counter.energy
                time = counter.processorTime
            }
            guard energy > 0 || time > 0 else { continue }
            used.append((pid, counter.start, energy, time))
            totalEnergy &+= energy
            totalTime &+= time
        }

        // Apple silicon counts energy. Elsewhere, fall back to processor time as the weight.
        let isMeasured = totalEnergy > 0
        func weight(_ entry: (pid: pid_t, start: UInt64, energy: UInt64, time: UInt64)) -> Double {
            isMeasured ? Double(entry.energy) / 1_000_000_000 : Double(entry.time) * ticksToSeconds
        }
        let total = isMeasured ? Double(totalEnergy) / 1_000_000_000 : Double(totalTime) * ticksToSeconds

        var owners: [String: OwnerEnergy] = [:]
        func add(_ amount: Double, to owner: ProcessOwner, process: String) {
            var entry = owners[owner.key] ?? OwnerEnergy(owner: owner, joules: 0, processes: [:])
            // The same agent can be an app in one process and a command-line tool in another.
            if entry.owner.bundlePath == nil, owner.bundlePath != nil { entry.owner = owner }
            entry.joules += amount
            entry.processes[process, default: 0] += amount
            owners[owner.key] = entry
        }

        var covered = 0.0
        var named = 0
        for entry in used.sorted(by: { weight($0) > weight($1) }) {
            let amount = weight(entry)
            guard amount > 0 else { continue }
            if named < Self.mostProcessesNamed, covered < total * Self.coverage {
                let resolved = catalog.resolve(pid: entry.pid, start: entry.start)
                add(amount, to: resolved.owner, process: resolved.processName)
                named += 1
            } else {
                add(amount, to: .other, process: "Many small tasks")
            }
            covered += amount
        }

        return EnergyInterval(
            seconds: Double(now - since) * ticksToSeconds,
            owners: owners,
            isMeasured: isMeasured
        )
    }
}

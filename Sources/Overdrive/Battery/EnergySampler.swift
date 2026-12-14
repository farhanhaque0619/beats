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
/// however far apart the readings are, so nothing has to be watched continuously.
///
/// A process that starts and finishes between two readings is never seen directly: think of
/// the hundreds of short compiler runs in a build. macOS adds each finished process's
/// processor time to whatever started it, so that time is picked up from there and counted
/// toward the same app or agent.
///
/// Only ever used from the battery model's serial queue.
final class EnergySampler {
    private struct Counters {
        var start: UInt64
        var energy: UInt64
        var processorTime: UInt64
        /// Processor time of this process's finished children, added by macOS as each exits.
        var finishedTime: UInt64
    }

    private let catalog = ProcessCatalog()
    private var previous: [pid_t: Counters] = [:]
    /// Who started each process, noted when the process is first seen. It includes the
    /// system-owned processes in between, like the `login` that sits between a terminal and
    /// its shell, so the chain can be followed past them.
    private var parents: [pid_t: pid_t] = [:]
    /// Processor time of processes that have gone, already counted while they ran, that the
    /// process inheriting it hasn't shown yet. A process can collect a finished child's time
    /// some while after the child exits, so each is kept for a couple of minutes.
    private var carriedDebts: [pid_t: (time: UInt64, deadline: UInt64)] = [:]
    /// Processor time of Overdrive's own audio threads at the last reading, to show the
    /// equalizer's share of Overdrive's energy separately.
    private var ownAudio: [UInt64: Double] = [:]
    private let ownID = getpid()
    private static let debtLifetime: TimeInterval = 120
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
        let audio = OwnThreads.audioThreadSeconds()
        let audioSeconds = OwnThreads.seconds(from: ownAudio, to: audio)
        ownAudio = audio
        var interval: EnergyInterval?
        if previousTicks > 0, now > previousTicks {
            interval = difference(from: previous, to: counters, since: previousTicks, now: now, ownAudioSeconds: audioSeconds)
        }
        // Only now, so a reused process ID can't replace the entry of the process that had
        // it before while that one is still being accounted for.
        noteParents(of: counters)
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

    /// Records who started each new process, and who started those in turn, then forgets
    /// processes that have gone.
    private func noteParents(of counters: [pid_t: Counters]) {
        for (pid, counter) in counters {
            // New processes, and ones whose parent has gone: those get adopted by the
            // system, and their time no longer goes where it would have.
            let isNew = previous[pid]?.start != counter.start
            let isOrphaned = parents[pid].map { $0 > 1 && counters[$0] == nil } ?? true
            guard isNew || isOrphaned else { continue }
            var ancestor = ProcessCatalog.parent(of: pid)
            parents[pid] = ancestor
            var hops = 0
            while ancestor > 1, hops < 16, parents[ancestor] == nil {
                let next = ProcessCatalog.parent(of: ancestor)
                parents[ancestor] = next
                ancestor = next
                hops += 1
            }
        }
        var keep = Set(counters.keys)
        for pid in counters.keys {
            var ancestor = parents[pid] ?? 0
            var hops = 0
            while ancestor > 1, hops < 16, !keep.contains(ancestor) {
                keep.insert(ancestor)
                ancestor = parents[ancestor] ?? 0
                hops += 1
            }
        }
        parents = parents.filter { keep.contains($0.key) }
        carriedDebts = carriedDebts.filter { counters[$0.key] != nil }
    }

    /// The processes that are the app or agent itself, leaving out things it started.
    func rootProcessIDs(ownedBy ownerKey: String) -> [pid_t] {
        var matches: [pid_t] = []
        for (pid, counter) in readCounters() {
            let resolved = catalog.resolve(pid: pid, start: counter.start)
            if resolved.owner.key == ownerKey, resolved.isRoot { matches.append(pid) }
        }
        return matches.sorted()
    }

    /// Every process to freeze for `ownerKey`, in the order to stop them. Resume in reverse.
    ///
    /// Order matters. A process that sees one of its children stop while it is still running
    /// may react: a shell takes the terminal away from a stopped job, and the job then can't
    /// read the keyboard when it wakes. So whatever started a process is always stopped
    /// before it and woken after it. For a command-line agent, that includes the shell
    /// waiting on it in the terminal.
    ///
    /// Returns nil when that can't be done: tmux and screen wake a stopped shell straight
    /// away, which would undo the ordering.
    func pauseOrder(for ownerKey: String) -> [pid_t]? {
        var members: [(pid: pid_t, depth: Int)] = []
        for (pid, counter) in readCounters() {
            let resolved = catalog.resolve(pid: pid, start: counter.start)
            if resolved.owner.key == ownerKey { members.append((pid, catalog.depth(of: pid))) }
        }
        members.sort { $0.depth != $1.depth ? $0.depth < $1.depth : $0.pid < $1.pid }
        let ids = Set(members.map(\.pid))
        var shells: [pid_t] = []
        for member in members {
            let parent = ProcessCatalog.parent(of: member.pid)
            guard !ids.contains(parent) else { continue }
            // Started by tmux or screen directly, with no shell in between.
            if Self.isMultiplexer(parent) { return nil }
            guard let shell = Self.waitingShell(of: member.pid), !ids.contains(shell.pid) else { continue }
            if shell.isInMultiplexer { return nil }
            if !shells.contains(shell.pid) { shells.append(shell.pid) }
        }
        return shells + members.map(\.pid)
    }

    private static let shellNames: Set<String> = ["zsh", "bash", "fish", "sh", "dash", "ksh", "tcsh", "csh", "nu", "xonsh", "elvish", "pwsh"]

    private static let multiplexerNames: Set<String> = ["tmux", "screen", "zellij"]

    /// The shell that is waiting on this process in a terminal, if there is one. The process
    /// has to be the terminal's foreground job, started directly by a shell that gave it a
    /// process group of its own. A shell that is only running a script shares its group
    /// with what it starts and isn't waiting in that sense, so it's left alone.
    private static func waitingShell(of pid: pid_t) -> (pid: pid_t, isInMultiplexer: Bool)? {
        guard let job = details(pid), job.e_tpgid != 0, job.pbi_pgid == job.e_tpgid else { return nil }
        let parent = pid_t(job.pbi_ppid)
        guard parent > 1, shellNames.contains(ProcessCatalog.shortName(of: parent)),
              let shell = details(parent), shell.pbi_pgid != job.pbi_pgid else { return nil }
        return (parent, isMultiplexer(pid_t(shell.pbi_ppid)))
    }

    private static func isMultiplexer(_ pid: pid_t) -> Bool {
        guard pid > 1 else { return false }
        let name = ProcessCatalog.shortName(of: pid).lowercased()
        return multiplexerNames.contains { name.hasPrefix($0) }
    }

    private static func details(_ pid: pid_t) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return info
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
                processorTime: info.ri_user_time &+ info.ri_system_time,
                finishedTime: info.ri_child_user_time &+ info.ri_child_system_time
            )
        }
        return result
    }

    private func difference(
        from before: [pid_t: Counters], to after: [pid_t: Counters], since: UInt64, now: UInt64,
        ownAudioSeconds: Double
    ) -> EnergyInterval {
        var used: [(pid: pid_t, start: UInt64, energy: UInt64, time: UInt64)] = []
        var totalEnergy: UInt64 = 0
        var totalTime: UInt64 = 0
        // Processor time each process gained from children that finished since the last reading.
        var finished: [pid_t: UInt64] = [:]
        for (pid, counter) in after {
            var energy: UInt64 = 0
            var time: UInt64 = 0
            if let old = before[pid], old.start == counter.start {
                energy = counter.energy >= old.energy ? counter.energy - old.energy : 0
                time = counter.processorTime >= old.processorTime ? counter.processorTime - old.processorTime : 0
                if counter.finishedTime > old.finishedTime { finished[pid] = counter.finishedTime - old.finishedTime }
            } else if counter.start >= since {
                // Started after the last reading, so everything it has used counts.
                energy = counter.energy
                time = counter.processorTime
                if counter.finishedTime > 0 { finished[pid] = counter.finishedTime }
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
                if entry.pid == ownID {
                    // Overdrive's own row, split into the equalizer and everything else, by
                    // how much of its processor time the audio threads used.
                    let ownSeconds = Double(entry.time) * ticksToSeconds
                    let share = ownSeconds > 0 ? min(ownAudioSeconds / ownSeconds, 1) : 0
                    if share > 0 { add(amount * share, to: resolved.owner, process: "Equalizer") }
                    if share < 1 { add(amount * (1 - share), to: resolved.owner, process: "Window and readings") }
                } else {
                    add(amount, to: resolved.owner, process: resolved.processName)
                }
                named += 1
            } else {
                add(amount, to: .other, process: "Many small tasks")
            }
            covered += amount
        }

        // Work that started and finished between the readings. A finished process hands its
        // whole lifetime to whatever started it, so the part already counted in earlier
        // readings is taken off first.
        var alreadyCounted: [pid_t: UInt64] = [:]
        for (pid, old) in before where after[pid]?.start != old.start {
            // The nearest thing above it that is still running is what inherits its time.
            var ancestor = parents[pid] ?? 0
            var hops = 0
            while ancestor > 1, hops < 16, after[ancestor] == nil {
                ancestor = parents[ancestor] ?? 0
                hops += 1
            }
            guard ancestor > 1, after[ancestor] != nil else { continue }
            alreadyCounted[ancestor, default: 0] &+= old.processorTime &+ old.finishedTime
        }
        // A process can be gone some while before its time shows up on whatever inherits
        // it, so what hasn't been matched yet is kept and tried again on later readings.
        let deadline = now &+ UInt64(Self.debtLifetime / ticksToSeconds)
        var debts = carriedDebts.filter { $0.value.deadline > now }
        for (pid, time) in alreadyCounted {
            debts[pid] = ((debts[pid]?.time ?? 0) &+ time, deadline)
        }
        var unseen: [(pid: pid_t, start: UInt64, time: UInt64)] = []
        var unseenTotal: UInt64 = 0
        for (pid, gained) in finished {
            let owed = debts[pid]?.time ?? 0
            if owed >= gained {
                debts[pid]?.time = owed - gained
            } else {
                debts[pid] = nil
                guard let counter = after[pid] else { continue }
                unseen.append((pid, counter.start, gained - owed))
                unseenTotal &+= gained - owed
            }
        }
        carriedDebts = debts.filter { $0.value.time > 0 }

        if unseenTotal > 0 {
            // It can't be more than every core busy for the whole interval, less the work
            // that was seen directly.
            let capacity = Double(now - since) * Double(ProcessInfo.processInfo.activeProcessorCount)
            let ceiling = max(capacity - Double(totalTime), 0)
            let trim = min(ceiling / Double(unseenTotal), 1)
            // Priced at the average energy per second of the work that was seen directly.
            let perTick = isMeasured && totalTime > 0
                ? Double(totalEnergy) / 1_000_000_000 / Double(totalTime)
                : ticksToSeconds
            for entry in unseen {
                let amount = Double(entry.time) * trim * perTick
                guard amount > 0 else { continue }
                let resolved = catalog.resolve(pid: entry.pid, start: entry.start)
                add(amount, to: resolved.owner, process: "Finished tasks")
            }
        }

        return EnergyInterval(
            seconds: Double(now - since) * ticksToSeconds,
            owners: owners,
            isMeasured: isMeasured
        )
    }
}

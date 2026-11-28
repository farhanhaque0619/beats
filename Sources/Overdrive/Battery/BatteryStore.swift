import Foundation

/// One point on the 24-hour chart.
struct BatteryHistoryPoint: Codable, Equatable {
    var date: Date
    var percent: Int
    var plugged: Bool
    /// Percent of the battery per hour the whole Mac was using, when it was measured.
    var drain: Double?
    /// The part of that used by AI agents.
    var agents: Double?
}

/// What used the battery since the Mac was last unplugged.
struct BatterySession: Codable, Equatable {
    struct Entry: Codable, Equatable {
        var name: String
        var kind: OwnerKind
        var bundlePath: String?
        var wattHours: Double
    }

    var started: Date
    var startPercent: Int
    var lastPercent: Int
    var lastSeen: Date
    /// Set when the charger was plugged back in.
    var ended: Date?
    /// Time the Mac was awake and being measured, in seconds.
    var awakeSeconds: Double = 0
    /// Screen, system and everything that can't be pinned on one app.
    var systemWattHours: Double = 0
    var entries: [String: Entry] = [:]
    /// What a full battery held when last measured. Turns watt-hours into percent.
    var fullChargeWattHours: Double?

    var percentUsed: Int { max(startPercent - lastPercent, 0) }
    var duration: TimeInterval { max((ended ?? lastSeen).timeIntervalSince(started), 0) }

    /// Percent of a full battery that this much energy is.
    func percent(of wattHours: Double) -> Double? {
        guard let fullChargeWattHours, fullChargeWattHours > 0 else { return nil }
        return wattHours / fullChargeWattHours * 100
    }
}

/// Keeps the battery history and the current session in a small file, so they survive
/// quitting Overdrive. Nothing here ever leaves the Mac.
enum BatteryStore {
    struct Contents: Codable {
        var history: [BatteryHistoryPoint] = []
        var session: BatterySession?
    }

    static let historyLength: TimeInterval = 24 * 60 * 60

    private static var url: URL? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return support.appendingPathComponent("Overdrive", isDirectory: true).appendingPathComponent("battery.json")
    }

    static func load() -> Contents {
        guard let url, let data = try? Data(contentsOf: url),
              var contents = try? JSONDecoder().decode(Contents.self, from: data) else { return Contents() }
        contents.history = trimmed(contents.history)
        return contents
    }

    static func save(_ contents: Contents) {
        guard let url else { return }
        let contents = Contents(history: trimmed(contents.history), session: contents.session)
        DispatchQueue.global(qos: .utility).async {
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(contents).write(to: url, options: .atomic)
            } catch {
                // History is a convenience; losing a save isn't worth interrupting anyone.
            }
        }
    }

    static func trimmed(_ history: [BatteryHistoryPoint]) -> [BatteryHistoryPoint] {
        let cutoff = Date().addingTimeInterval(-historyLength)
        return history.filter { $0.date >= cutoff }
    }
}

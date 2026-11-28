import Foundation
import IOKit
import IOKit.ps

/// The Mac's internal battery, as the menu bar battery icon sees it.
struct PowerSourceStatus: Equatable {
    var percent: Int
    var isCharging: Bool
    var onAC: Bool
    /// Minutes until empty (on battery) or full (charging), when macOS has an estimate.
    var minutesRemaining: Int?
}

enum PowerSource {
    /// Posted on the main thread whenever the battery level or the charger changes.
    static let didChange = Notification.Name("overdrive.powerSourceDidChange")

    private static var isNotifying = false

    static func current() -> PowerSourceStatus? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let description = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            let current = description[kIOPSCurrentCapacityKey] as? Int ?? 0
            let maximum = max(description[kIOPSMaxCapacityKey] as? Int ?? 100, 1)
            let charging = description[kIOPSIsChargingKey] as? Bool ?? false
            let onAC = description[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            let key = charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey
            let minutes = (description[key] as? Int).flatMap { $0 > 0 ? $0 : nil }
            return PowerSourceStatus(
                percent: Int((Double(current) / Double(maximum) * 100).rounded()),
                isCharging: charging,
                onAC: onAC,
                minutesRemaining: minutes
            )
        }
        return nil
    }

    /// Asks macOS to tell us when the battery changes, so nothing has to poll for it.
    /// Call from the main thread; repeat calls do nothing.
    static func startNotifications() {
        guard !isNotifying else { return }
        isNotifying = true
        let callback: IOPowerSourceCallbackType = { _ in
            NotificationCenter.default.post(name: PowerSource.didChange, object: nil)
        }
        guard let source = IOPSNotificationCreateRunLoopSource(callback, nil)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }
}

/// Everything the battery reports about itself at one moment.
struct BatteryReading: Equatable {
    var percent: Int
    var onAC: Bool
    var isCharging: Bool
    var minutesRemaining: Int?
    /// Milliamps flowing into (positive) or out of (negative) the battery at this instant.
    var milliamps: Double?
    /// The same, averaged by the battery's own gauge over the last little while. Steadier,
    /// so it's the better figure for working out how fast the battery is draining.
    var averageMilliamps: Double?
    var millivolts: Double?
    /// What the battery holds when full today, in milliamp-hours.
    var fullChargeMilliampHours: Double?
    var designMilliampHours: Double?
    var cycleCount: Int?
    var temperature: Double?
    var adapterWatts: Int?

    /// Watts flowing into (positive) or out of (negative) the battery.
    var watts: Double? {
        guard let milliamps, let millivolts else { return nil }
        return millivolts * milliamps / 1_000_000
    }

    /// Watt-hours in a full battery at the present voltage. Dividing an app's watts by this
    /// gives the share of the battery it would use in an hour.
    var fullChargeWattHours: Double? {
        guard let fullChargeMilliampHours, let millivolts, fullChargeMilliampHours > 0, millivolts > 0 else { return nil }
        return fullChargeMilliampHours * millivolts / 1_000_000
    }

    var healthPercent: Int? {
        guard let fullChargeMilliampHours, let designMilliampHours, designMilliampHours > 0 else { return nil }
        return Int((fullChargeMilliampHours / designMilliampHours * 100).rounded())
    }

    /// Watts leaving the battery while the Mac runs from it; nil on the charger.
    var drainWatts: Double? {
        guard !onAC, let millivolts, let current = averageMilliamps ?? milliamps, current < 0 else { return nil }
        return millivolts * -current / 1_000_000
    }
}

enum BatteryReader {
    /// Reads the battery's state. Returns nil on a Mac without a battery.
    static func read() -> BatteryReading? {
        guard let status = PowerSource.current() else { return nil }
        var reading = BatteryReading(
            percent: status.percent,
            onAC: status.onAC,
            isCharging: status.isCharging,
            minutesRemaining: status.minutesRemaining
        )
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceNameMatching("AppleSmartBattery"))
        guard service != 0 else { return reading }
        defer { IOObjectRelease(service) }
        var unmanaged: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &unmanaged, kCFAllocatorDefault, 0) == kIOReturnSuccess,
              let properties = unmanaged?.takeRetainedValue() as? [String: Any] else { return reading }

        func number(_ key: String) -> NSNumber? { properties[key] as? NSNumber }
        reading.cycleCount = number("CycleCount")?.intValue
        if let design = number("DesignCapacity")?.doubleValue, design > 0 {
            reading.designMilliampHours = design
        }
        // Apple silicon reports "MaxCapacity" as a percentage, so the raw value comes first.
        let full = [number("AppleRawMaxCapacity"), number("NominalChargeCapacity"), number("MaxCapacity")]
            .compactMap { $0?.doubleValue }
            .first { $0 > 200 }
        reading.fullChargeMilliampHours = full ?? reading.designMilliampHours
        if let temperature = number("Temperature")?.doubleValue, temperature > 0 {
            reading.temperature = temperature / 100
        }
        if let voltage = number("Voltage")?.doubleValue, voltage > 0 {
            reading.millivolts = voltage
        }
        if let amperage = (number("InstantAmperage") ?? number("Amperage"))?.int64Value {
            reading.milliamps = Double(amperage)
        }
        if let amperage = (number("Amperage") ?? number("InstantAmperage"))?.int64Value {
            reading.averageMilliamps = Double(amperage)
        }
        if let adapter = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any] {
            reading.adapterWatts = adapter[kIOPSPowerAdapterWattsKey] as? Int
        }
        return reading
    }
}

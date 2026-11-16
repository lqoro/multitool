import Foundation

struct BatteryInfo: Equatable {
    var isInstalled = false
    var chargePercent: Int?
    var maximumCapacityPercent: Int?
    var cycleCount: Int?
    var ratedCycles = BatteryParsing.defaultRatedCycles
    var temperatureCelsius: Double?
    var condition: String?
    var isCharging = false
    var isPluggedIn = false
    var isFullyCharged = false
    var designCapacitymAh: Int?
    var currentMaxCapacitymAh: Int?
    var minutesRemaining: Int?
    var chargerWatts: Int?
    var chargerName: String?
}

struct AccessoryBattery: Equatable, Identifiable {
    struct Level: Equatable {
        let label: String
        let percent: Int
    }

    let name: String
    var kind: String?
    var levels: [Level]
    var id: String { name }
    var lowest: Int { levels.map(\.percent).min() ?? 0 }
}

enum BatteryParsing {
    static let ioreg = "/usr/sbin/ioreg"
    static let systemProfiler = "/usr/sbin/system_profiler"
    static let defaultRatedCycles = 1000
    /// ioreg reports "no estimate yet" as 65535 minutes.
    static let unknownMinutes = 65_535

    static let batteryArguments = ["-r", "-c", "AppleSmartBattery", "-a"]
    static let accessoryArguments = ["-r", "-k", "BatteryPercent", "-a"]
    static let powerProfileArguments = ["SPPowerDataType", "-json"]
    static let bluetoothProfileArguments = ["SPBluetoothDataType", "-json"]

    /// Parses `ioreg -r -c AppleSmartBattery -a` (an XML plist array).
    static func parseBattery(ioregPlist data: Data) -> BatteryInfo {
        var info = BatteryInfo()
        guard let entries = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [[String: Any]],
              let battery = entries.first else { return info }
        info.isInstalled = battery["BatteryInstalled"] as? Bool ?? false
        info.isCharging = battery["IsCharging"] as? Bool ?? false
        info.isPluggedIn = battery["ExternalConnected"] as? Bool ?? false
        info.isFullyCharged = battery["FullyCharged"] as? Bool ?? false
        if let adapter = battery["AdapterDetails"] as? [String: Any] {
            info.chargerWatts = (adapter["Watts"] as? Int).flatMap { $0 > 0 ? $0 : nil }
            info.chargerName = (adapter["Name"] as? String ?? adapter["Description"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        }
        guard info.isInstalled else { return info }

        info.cycleCount = battery["CycleCount"] as? Int
        if let rated = battery["DesignCycleCount9C"] as? Int, rated > 0 { info.ratedCycles = rated }
        info.designCapacitymAh = (battery["DesignCapacity"] as? Int).flatMap { $0 > 0 ? $0 : nil }
        // Apple silicon reports MaxCapacity as a percentage and the real figure as AppleRawMaxCapacity;
        // Intel Macs report mAh in MaxCapacity.
        let rawMax = battery["AppleRawMaxCapacity"] as? Int ?? battery["NominalChargeCapacity"] as? Int
        let maxCapacity = battery["MaxCapacity"] as? Int
        let current = battery["CurrentCapacity"] as? Int
        if let rawMax, rawMax > 0 {
            info.currentMaxCapacitymAh = rawMax
            if let current, let maxCapacity, maxCapacity > 0 { info.chargePercent = percent(current, of: maxCapacity) }
        } else if let maxCapacity, maxCapacity > 100 {
            info.currentMaxCapacitymAh = maxCapacity
            if let current { info.chargePercent = percent(current, of: maxCapacity) }
        } else if let current, let maxCapacity, maxCapacity > 0 {
            info.chargePercent = percent(current, of: maxCapacity)
        }
        if let design = info.designCapacitymAh, let currentMax = info.currentMaxCapacitymAh {
            info.maximumCapacityPercent = percent(currentMax, of: design)
        }
        // Hundredths of a degree Celsius.
        if let raw = battery["Temperature"] as? Int, raw > 0 { info.temperatureCelsius = Double(raw) / 100 }
        if let minutes = battery["TimeRemaining"] as? Int, minutes > 0, minutes < unknownMinutes { info.minutesRemaining = minutes }
        return info
    }

    /// Adds what only `system_profiler SPPowerDataType -json` knows: the condition and the figure
    /// System Settings shows for maximum capacity. Also fills in the charger if ioreg had none.
    static func merge(powerProfile data: Data, into info: BatteryInfo) -> BatteryInfo {
        var info = info
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sections = root["SPPowerDataType"] as? [[String: Any]] else { return info }
        for section in sections {
            if let health = section["sppower_battery_health_info"] as? [String: Any] {
                if let condition = health["sppower_battery_health"] as? String { info.condition = condition }
                if let text = health["sppower_battery_health_maximum_capacity"] as? String, let value = leadingInt(text) {
                    info.maximumCapacityPercent = value
                }
                if info.cycleCount == nil { info.cycleCount = health["sppower_battery_cycle_count"] as? Int }
            }
            if section["_name"] as? String == "sppower_ac_charger_information" {
                if info.chargerWatts == nil, let value = section["sppower_ac_charger_watts"].flatMap({ leadingInt("\($0)") }), value > 0 {
                    info.chargerWatts = value
                }
                if info.chargerName == nil { info.chargerName = section["sppower_ac_charger_name"] as? String }
            }
        }
        return info
    }

    /// Connected Bluetooth devices that report a battery, from `system_profiler SPBluetoothDataType -json`.
    static func parseBluetoothAccessories(_ data: Data) -> [AccessoryBattery] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let controllers = root["SPBluetoothDataType"] as? [[String: Any]] else { return [] }
        let fields = [("device_batteryLevelMain", "Battery"), ("device_batteryLevelLeft", "Left"),
                      ("device_batteryLevelRight", "Right"), ("device_batteryLevelCase", "Case")]
        var result: [AccessoryBattery] = []
        for controller in controllers {
            for device in controller["device_connected"] as? [[String: Any]] ?? [] {
                for (name, value) in device {
                    guard let properties = value as? [String: Any] else { continue }
                    let levels = fields.compactMap { key, label in
                        (properties[key] as? String).flatMap(leadingInt).map { AccessoryBattery.Level(label: label, percent: $0) }
                    }
                    if !levels.isEmpty {
                        result.append(AccessoryBattery(name: name, kind: properties["device_minorType"] as? String, levels: levels))
                    }
                }
            }
        }
        return result
    }

    /// Magic Mouse / Keyboard / Trackpad levels from `ioreg -r -k BatteryPercent -a`.
    static func parseIORegAccessories(_ data: Data) -> [AccessoryBattery] {
        guard let entries = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [[String: Any]] else { return [] }
        return entries.compactMap { entry in
            guard let percent = entry["BatteryPercent"] as? Int, let name = entry["Product"] as? String, !name.isEmpty else { return nil }
            return AccessoryBattery(name: name, kind: nil, levels: [.init(label: "Battery", percent: percent)])
        }
    }

    /// Bluetooth entries win; ioreg adds devices Bluetooth did not report.
    static func mergeAccessories(_ bluetooth: [AccessoryBattery], _ ioreg: [AccessoryBattery]) -> [AccessoryBattery] {
        let known = Set(bluetooth.map(\.name))
        var seen = Set<String>()
        let extra = ioreg.filter { !known.contains($0.name) && seen.insert($0.name).inserted }
        return (bluetooth + extra).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func percent(_ value: Int, of total: Int) -> Int {
        min(max(Int((Double(value) / Double(total) * 100).rounded()), 0), 100)
    }

    /// "92%" -> 92, "96" -> 96.
    static func leadingInt(_ text: String) -> Int? {
        Int(text.trimmingCharacters(in: .whitespaces).prefix { $0.isNumber })
    }

    static func timeText(minutes: Int) -> String {
        minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes) min"
    }
}

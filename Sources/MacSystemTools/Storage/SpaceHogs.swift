import Foundation

struct HogItem: Identifiable, Hashable {
    let url: URL
    let title: String
    let detail: String
    var size: Int64 = 0
    var id: String { url.path }
}

struct HogCategory: Identifiable {
    let source: SpaceHogs.Source
    var items: [HogItem]
    var id: String { source.id }
    var totalSize: Int64 { items.reduce(0) { $0 + $1.size } }
}

/// The usual places that quietly fill a disk. Everything is relative to the home folder.
enum SpaceHogs {
    enum Kind { case whole, children, backups, simulators, oldDownloads }

    struct Source: Identifiable {
        let id: String
        let title: String
        let note: String
        let symbol: String
        let kind: Kind
        let paths: [String]
    }

    static let oldDownloadDays = 90
    /// Items smaller than this are not worth listing.
    static let minimumListedSize: Int64 = 1_000_000

    static let sources: [Source] = [
        Source(id: "deriveddata", title: "Xcode build data", note: "Rebuilt the next time you build each project.", symbol: "hammer",
               kind: .children, paths: ["Library/Developer/Xcode/DerivedData"]),
        Source(id: "archives", title: "Xcode archives", note: "Keep archives of released apps: they are needed to read crash reports.", symbol: "archivebox",
               kind: .children, paths: ["Library/Developer/Xcode/Archives"]),
        Source(id: "devicesupport", title: "Xcode device support", note: "Debug symbols per OS version. Downloaded again when a device connects.", symbol: "iphone.gen3",
               kind: .children, paths: ["Library/Developer/Xcode/iOS DeviceSupport", "Library/Developer/Xcode/watchOS DeviceSupport", "Library/Developer/Xcode/tvOS DeviceSupport", "Library/Developer/Xcode/visionOS DeviceSupport"]),
        Source(id: "simulators", title: "iOS simulators", note: "Simulator devices and their app data. Recreate them from Xcode when needed.", symbol: "ipad.and.iphone",
               kind: .simulators, paths: ["Library/Developer/CoreSimulator/Devices"]),
        Source(id: "simcaches", title: "Simulator caches", note: "Rebuilt by the simulator.", symbol: "internaldrive",
               kind: .whole, paths: ["Library/Developer/CoreSimulator/Caches"]),
        Source(id: "backups", title: "iPhone and iPad backups", note: "Safe to remove if a newer backup exists or the device backs up to iCloud.", symbol: "externaldrive.badge.icloud",
               kind: .backups, paths: ["Library/Application Support/MobileSync/Backup"]),
        Source(id: "caches", title: "App caches", note: "Apps rebuild their caches as needed. Quit the app first.", symbol: "shippingbox",
               kind: .children, paths: ["Library/Caches"]),
        Source(id: "devcaches", title: "Package manager caches", note: "Downloaded packages; fetched again on the next install.", symbol: "cube.box",
               kind: .whole, paths: [".npm/_cacache", ".gradle/caches", ".cargo/registry", ".cache"]),
        Source(id: "logs", title: "Logs", note: "Old diagnostic logs.", symbol: "doc.text",
               kind: .children, paths: ["Library/Logs"]),
        Source(id: "downloads", title: "Old downloads", note: "In Downloads and untouched for \(oldDownloadDays) days or more.", symbol: "arrow.down.circle",
               kind: .oldDownloads, paths: ["Downloads"]),
    ]

    /// Candidate items for `source` under `home`, without sizes.
    static func items(for source: Source, home: URL, now: Date = Date()) -> [HogItem] {
        let manager = FileManager.default
        var items: [HogItem] = []
        for path in source.paths {
            let folder = home.appendingPathComponent(path)
            guard manager.fileExists(atPath: folder.path) else { continue }
            if source.kind == .whole {
                items.append(HogItem(url: folder, title: folder.lastPathComponent, detail: "~/" + path))
                continue
            }
            let keys: [URLResourceKey] = [.contentModificationDateKey, .addedToDirectoryDateKey]
            let children = (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [])) ?? []
            for child in children where child.lastPathComponent != ".DS_Store" && child.lastPathComponent != ".localized" {
                switch source.kind {
                case .backups:
                    let info = plist(at: child.appendingPathComponent("Info.plist"))
                    let described = describeBackup(info: info, folderName: child.lastPathComponent)
                    items.append(HogItem(url: child, title: described.title, detail: described.detail))
                case .simulators:
                    guard let info = plist(at: child.appendingPathComponent("device.plist")) else { continue }
                    let described = describeSimulator(device: info, folderName: child.lastPathComponent)
                    items.append(HogItem(url: child, title: described.title, detail: described.detail))
                case .oldDownloads:
                    let values = try? child.resourceValues(forKeys: Set(keys))
                    guard let latest = [values?.contentModificationDate, values?.addedToDirectoryDate].compactMap({ $0 }).max(),
                          isOld(latest, now: now) else { continue }
                    items.append(HogItem(url: child, title: child.lastPathComponent, detail: "Last touched " + dateText(latest)))
                default:
                    items.append(HogItem(url: child, title: child.lastPathComponent, detail: "~/" + path))
                }
            }
        }
        return items
    }

    static func isOld(_ date: Date, now: Date, days: Int = oldDownloadDays) -> Bool {
        now.timeIntervalSince(date) >= TimeInterval(days) * 86_400
    }

    /// Title and detail for a MobileSync backup from its Info.plist.
    static func describeBackup(info: [String: Any]?, folderName: String) -> (title: String, detail: String) {
        guard let info else { return (folderName, "Backup without readable details") }
        let name = info["Device Name"] as? String ?? info["Display Name"] as? String ?? folderName
        var parts: [String] = []
        if let product = info["Product Name"] as? String ?? info["Product Type"] as? String { parts.append(product) }
        if let version = info["Product Version"] as? String { parts.append("iOS \(version)") }
        if let date = info["Last Backup Date"] as? Date { parts.append("last backup " + dateText(date)) }
        return (name, parts.isEmpty ? "Device backup" : parts.joined(separator: " · "))
    }

    /// Title and detail for a simulator from its device.plist.
    static func describeSimulator(device: [String: Any], folderName: String) -> (title: String, detail: String) {
        let name = device["name"] as? String ?? folderName
        // "com.apple.CoreSimulator.SimRuntime.iOS-18-2" -> "iOS 18.2"
        let runtime = (device["runtime"] as? String)?.split(separator: ".").last.map(String.init) ?? ""
        let parts = runtime.split(separator: "-").map(String.init)
        let pretty = parts.isEmpty ? "Simulator" : parts[0] + (parts.count > 1 ? " " + parts.dropFirst().joined(separator: ".") : "")
        return (name, pretty)
    }

    static func dateText(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .omitted)
    }

    private static func plist(at url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }
}

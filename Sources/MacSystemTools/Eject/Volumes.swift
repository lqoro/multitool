import AppKit
import KitCore

/// A mounted volume that can be ejected or unmounted.
struct EjectableVolume: Identifiable, Equatable {
    enum Kind: String { case external = "External drive", card = "Card or removable", diskImage = "Disk image", network = "Network share" }

    let url: URL
    let name: String
    let kind: Kind
    let totalBytes: Int64
    let availableBytes: Int64
    let format: String
    var id: String { url.path }
}

/// The resource values that decide whether a volume is listed. Kept separate so the rule is testable.
struct VolumeFacts {
    var path: String
    var name: String
    var isRoot = false
    var isInternal: Bool?
    var isEjectable = false
    var isRemovable = false
    var isLocal = true
    var isBrowsable = true
    var busProtocol: String?
    var totalBytes: Int64 = 0
    var availableBytes: Int64 = 0
    var format = ""
}

enum Volumes {
    static let diskutil = "/usr/sbin/diskutil"

    static func infoArguments(path: String) -> [String] { ["info", "-plist", path] }

    /// The kind of an ejectable volume, or nil for the startup disk, system volumes and internal disks.
    static func kind(of facts: VolumeFacts) -> EjectableVolume.Kind? {
        if facts.isRoot || facts.path == "/" || facts.path.hasPrefix("/System/Volumes") || !facts.isBrowsable { return nil }
        if !facts.isLocal { return .network }
        if facts.busProtocol == "Disk Image" { return .diskImage }
        if facts.isInternal == true && !facts.isEjectable && !facts.isRemovable { return nil }
        if facts.busProtocol == "Secure Digital" || facts.isRemovable { return .card }
        if facts.isEjectable || facts.isInternal == false { return .external }
        return nil
    }

    /// `BusProtocol` from `diskutil info -plist`, e.g. "USB", "Disk Image".
    static func parseBusProtocol(_ plist: Data) -> String? {
        let info = try? PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any]
        return info?["BusProtocol"] as? String
    }

    static let keys: Set<URLResourceKey> = [
        .volumeNameKey, .volumeLocalizedNameKey, .volumeIsRootFileSystemKey, .volumeIsInternalKey, .volumeIsEjectableKey,
        .volumeIsRemovableKey, .volumeIsLocalKey, .volumeIsBrowsableKey, .volumeTotalCapacityKey,
        .volumeAvailableCapacityKey, .volumeLocalizedFormatDescriptionKey,
    ]

    /// Every mounted volume that can be ejected. Asks diskutil only about candidate local volumes.
    static func list() async -> [EjectableVolume] {
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: [.skipHiddenVolumes]) ?? []
        var result: [EjectableVolume] = []
        for url in urls {
            guard let values = try? url.resourceValues(forKeys: keys) else { continue }
            var facts = VolumeFacts(path: url.path, name: values.volumeLocalizedName ?? values.volumeName ?? url.lastPathComponent)
            facts.isRoot = values.volumeIsRootFileSystem ?? false
            facts.isInternal = values.volumeIsInternal
            facts.isEjectable = values.volumeIsEjectable ?? false
            facts.isRemovable = values.volumeIsRemovable ?? false
            facts.isLocal = values.volumeIsLocal ?? true
            facts.isBrowsable = values.volumeIsBrowsable ?? true
            facts.totalBytes = Int64(values.volumeTotalCapacity ?? 0)
            facts.availableBytes = Int64(values.volumeAvailableCapacity ?? 0)
            facts.format = values.volumeLocalizedFormatDescription ?? ""
            if facts.isLocal && !facts.isRoot && facts.path.hasPrefix("/Volumes/"),
               let info = try? await Shell.run(diskutil, infoArguments(path: url.path)), info.succeeded {
                facts.busProtocol = parseBusProtocol(Data(info.stdout.utf8))
            }
            guard let kind = kind(of: facts) else { continue }
            result.append(EjectableVolume(url: url, name: facts.name, kind: kind, totalBytes: facts.totalBytes,
                                          availableBytes: facts.availableBytes, format: facts.format))
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Unmounts the volume and ejects its device, as Finder's Eject does.
    static func eject(_ volume: EjectableVolume) async throws {
        try await Task.detached {
            do {
                try NSWorkspace.shared.unmountAndEjectDevice(at: volume.url)
            } catch {
                throw ToolError("\(volume.name) could not be ejected. An app may still be using it: quit apps that have files open on it, then try again. (\(error.localizedDescription))")
            }
        }.value
    }
}

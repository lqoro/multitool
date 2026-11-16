import Foundation

/// A privacy permission `tccutil` can reset.
struct TCCService: Identifiable, Hashable {
    let id: String
    let title: String
    /// Anchor of the matching Privacy & Security pane, if it has one.
    let settingsAnchor: String?

    static let all = TCCService(id: "All", title: "All permissions", settingsAnchor: nil)

    static let services: [TCCService] = [
        TCCService(id: "ScreenCapture", title: "Screen Recording", settingsAnchor: "Privacy_ScreenCapture"),
        TCCService(id: "Microphone", title: "Microphone", settingsAnchor: "Privacy_Microphone"),
        TCCService(id: "Camera", title: "Camera", settingsAnchor: "Privacy_Camera"),
        TCCService(id: "Accessibility", title: "Accessibility", settingsAnchor: "Privacy_Accessibility"),
        TCCService(id: "ListenEvent", title: "Input Monitoring", settingsAnchor: "Privacy_ListenEvent"),
        TCCService(id: "SystemPolicyAllFiles", title: "Full Disk Access", settingsAnchor: "Privacy_AllFiles"),
        TCCService(id: "AppleEvents", title: "Automation", settingsAnchor: "Privacy_Automation"),
        TCCService(id: "Photos", title: "Photos", settingsAnchor: "Privacy_Photos"),
        TCCService(id: "AddressBook", title: "Contacts", settingsAnchor: "Privacy_Contacts"),
        TCCService(id: "Calendar", title: "Calendars", settingsAnchor: "Privacy_Calendars"),
        TCCService(id: "Reminders", title: "Reminders", settingsAnchor: "Privacy_Reminders"),
        TCCService(id: "SystemPolicyDownloadsFolder", title: "Downloads folder", settingsAnchor: "Privacy_FilesAndFolders"),
        TCCService(id: "SystemPolicyDesktopFolder", title: "Desktop folder", settingsAnchor: "Privacy_FilesAndFolders"),
        TCCService(id: "SystemPolicyDocumentsFolder", title: "Documents folder", settingsAnchor: "Privacy_FilesAndFolders"),
        TCCService(id: "BluetoothAlways", title: "Bluetooth", settingsAnchor: "Privacy_Bluetooth"),
        all,
    ]

    static let tccutil = "/usr/bin/tccutil"

    /// `tccutil reset <Service> <bundle id>`. Nil when the bundle id is unusable, so nothing can widen
    /// the reset to every app on the Mac.
    static func resetArguments(service: TCCService, bundleID: String?) -> [String]? {
        guard let bundleID, AppBundle.isValidBundleID(bundleID) else { return nil }
        return ["reset", service.id, bundleID]
    }

    var settingsURL: URL? {
        let base = "x-apple.systempreferences:com.apple.preference.security"
        return URL(string: settingsAnchor.map { "\(base)?\($0)" } ?? base)
    }
}

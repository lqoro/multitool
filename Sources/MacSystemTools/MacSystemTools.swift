import SwiftUI
import KitCore

/// Registry for this module. One `Tool` per tool; each tool's view lives in its own folder.
public enum MacSystemTools {
    @MainActor public static var all: [Tool] {
        [
            Tool(id: "mac.storage", name: "Storage Explorer", summary: "See what fills your disk and clear space hogs safely.",
                 category: .mac, symbol: "internaldrive",
                 keywords: ["disk", "space", "storage", "free up", "cache", "xcode", "deriveddata", "simulator", "backup", "large files"]) {
                StorageExplorerView()
            },
            Tool(id: "mac.battery", name: "Battery Health", summary: "Capacity, cycle count, temperature, charger and accessory levels.",
                 category: .mac, symbol: "battery.75percent",
                 keywords: ["battery", "cycles", "capacity", "charger", "airpods", "mouse", "keyboard", "health"]) {
                BatteryHealthView()
            },
            Tool(id: "mac.uninstall", name: "Uninstall App", summary: "Remove an app with the caches, preferences and data it leaves behind.",
                 category: .mac, symbol: "trash.square",
                 keywords: ["uninstall", "remove", "delete app", "leftovers", "cleaner", "library"]) {
                UninstallAppView()
            },
            Tool(id: "mac.eject", name: "Eject All Disks", summary: "Safely eject every external drive, card and disk image at once.",
                 category: .mac, symbol: "eject",
                 keywords: ["eject", "unmount", "usb", "drive", "disk image", "dmg", "sd card"]) {
                EjectDisksView()
            },
            Tool(id: "mac.loginitems", name: "Login & Background Items", summary: "See what starts with your Mac, who signed it, and turn off what you don't need.",
                 category: .mac, symbol: "power",
                 keywords: ["login items", "startup", "launch agent", "daemon", "background", "launchctl"]) {
                LoginItemsView()
            },
            Tool(id: "mac.fixdamaged", name: "Fix \"App Is Damaged\"", summary: "Check who signed an app that won't open and clear its download quarantine.",
                 category: .mac, symbol: "bandage",
                 keywords: ["damaged", "can't be opened", "quarantine", "gatekeeper", "xattr", "codesign", "notarized"]) {
                FixDamagedView()
            },
            Tool(id: "mac.resetpermissions", name: "Reset Permissions", summary: "Make macOS ask again for an app's camera, microphone or screen access.",
                 category: .mac, symbol: "hand.raised",
                 keywords: ["privacy", "permission", "tcc", "tccutil", "screen recording", "microphone", "camera", "accessibility"]) {
                ResetPermissionsView()
            },
            Tool(id: "mac.hiddensettings", name: "Hidden Settings", summary: "Turn on useful macOS settings that System Settings doesn't show.",
                 category: .mac, symbol: "slider.horizontal.3",
                 keywords: ["defaults", "dock", "finder", "hidden files", "screenshot", "ds_store", "textedit", "tweaks"]) {
                HiddenSettingsView()
            },
        ]
    }
}

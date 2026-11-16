import SwiftUI
import KitCore

/// Registry for this module. Add one `Tool` per tool; keep each tool's view in its own file.
public enum MacUtilityTools {
    @MainActor public static var all: [Tool] {
        [
            Tool(id: "mac.speedtest", name: "Network Speed Test",
                 summary: "Measure download, upload and responsiveness with the test built into macOS.",
                 category: .mac, symbol: "speedometer", keywords: ["internet", "bandwidth", "networkquality", "rpm", "latency"]) { SpeedTestView() },
            Tool(id: "mac.wifi", name: "Wi-Fi Password & QR",
                 summary: "Reveal a saved Wi-Fi password and make a QR code guests can scan to join.",
                 category: .mac, symbol: "wifi", keywords: ["wireless", "password", "qr", "share", "guest"]) { WiFiView() },
            Tool(id: "mac.keepawake", name: "Keep Awake",
                 summary: "Stop the Mac sleeping for a set time or until you switch it off.",
                 category: .mac, symbol: "cup.and.saucer", keywords: ["sleep", "caffeine", "amphetamine", "insomnia"]) { KeepAwakeView() },
            Tool(id: "mac.presentation", name: "Presentation Mode",
                 summary: "Hide desktop icons and the Dock and stay awake, then put it all back.",
                 category: .mac, symbol: "rectangle.inset.filled.and.person.filled", keywords: ["screen share", "demo", "desktop icons", "dock", "focus"]) { PresentationView() },
            Tool(id: "mac.cleankeyboard", name: "Clean Keyboard",
                 summary: "Ignore key presses for a short while so you can wipe the keyboard.",
                 category: .mac, symbol: "keyboard", keywords: ["lock", "wipe", "clean", "screen"]) { CleanKeyboardView() },
            Tool(id: "mac.deadpixel", name: "Dead Pixel Test",
                 summary: "Fill every display with solid colours to spot dead or stuck pixels.",
                 category: .mac, symbol: "square.grid.3x3.fill", keywords: ["display", "monitor", "stuck", "backlight"]) { DeadPixelView() },
            Tool(id: "mac.display", name: "Display Control",
                 summary: "Set brightness, contrast and volume of external monitors from the Mac.",
                 category: .mac, symbol: "sun.max", keywords: ["ddc", "monitor", "brightness", "contrast", "volume", "dim"]) { DisplayControlView() },
            Tool(id: "mac.mouse", name: "Mouse Fixes",
                 summary: "Reverse only the mouse wheel, speed it up or make it glide.",
                 category: .mac, symbol: "computermouse", keywords: ["scroll", "direction", "natural", "wheel", "smooth"]) { MouseFixesView() },
        ]
    }

    /// Call once at app launch: re-installs the mouse-wheel fix and restores display levels if enabled.
    @MainActor public static func startup() {
        PresentationController.shared.restoreIfInterrupted()
        MouseFixesController.shared.apply()
        DisplayController.shared.restoreIfEnabled()
    }

    /// Call at app quit: releases taps and power assertions and restores Dock, desktop icons and gamma.
    @MainActor public static func shutdown() {
        CleanKeyboardController.shared.stop()
        DeadPixelController.shared.stop()
        KeepAwakeController.shared.stop()
        PresentationController.shared.turnOff()
        MouseFixesController.shared.stop()
        DisplayController.shared.shutdown()
    }
}

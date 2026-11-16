import Foundation
import IOKit.pwr_mgt
import IOKit.ps

/// One IOKit power assertion. Each owner keeps its own, so Keep Awake and Presentation Mode never
/// release each other's.
final class PowerAssertion {
    private var id: IOPMAssertionID = 0
    private(set) var isHeld = false
    private(set) var keepsDisplayOn = false

    /// Takes (or re-takes with a different type) the assertion. Throws if macOS refuses.
    func hold(keepDisplayOn: Bool, reason: String) throws {
        if isHeld && keepsDisplayOn == keepDisplayOn { return }
        release()
        let type = (keepDisplayOn ? kIOPMAssertionTypePreventUserIdleDisplaySleep : kIOPMAssertionTypePreventUserIdleSystemSleep) as CFString
        let status = IOPMAssertionCreateWithName(type, IOPMAssertionLevel(kIOPMAssertionLevelOn), reason as CFString, &id)
        guard status == kIOReturnSuccess else {
            throw PowerAssertionError(code: status)
        }
        isHeld = true
        keepsDisplayOn = keepDisplayOn
    }

    func release() {
        guard isHeld else { return }
        IOPMAssertionRelease(id)
        id = 0
        isHeld = false
    }

    deinit { release() }

    /// True when the Mac runs from the power adapter (always true for desktops).
    static var isOnACPower: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? else { return true }
        return type == kIOPMACPowerKey
    }
}

struct PowerAssertionError: LocalizedError {
    let code: IOReturn
    var errorDescription: String? { "macOS refused the stay-awake request (IOKit error \(code))." }
}

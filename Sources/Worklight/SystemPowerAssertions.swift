import Foundation
import IOKit.pwr_mgt
import WorklightCore

struct SystemPowerAssertions: PowerAsserting {
    func create(reason: String) -> UInt32? {
        var id: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                                                IOPMAssertionLevel(kIOPMAssertionLevelOn), reason as CFString, &id)
        return result == kIOReturnSuccess ? id : nil
    }

    func release(_ id: UInt32) -> Bool {
        IOPMAssertionRelease(id) == kIOReturnSuccess
    }
}

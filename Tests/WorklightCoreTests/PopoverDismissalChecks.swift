import CoreGraphics
import Foundation
import WorklightCore

func checkPopoverDismissal() throws {
    let button = CGRect(x: -100, y: 800, width: 40, height: 24)
    let statusItem = CGRect(x: -100, y: 798, width: 40, height: 30)
    let windowBounds = CGRect(origin: .zero, size: statusItem.size)
    let panel = CGRect(x: -300, y: 500, width: 356, height: 298)

    for location in [CGPoint(x: 20, y: 28), CGPoint(x: 20, y: 30),
                     CGPoint(x: 0, y: 30), CGPoint(x: 40, y: 30)] {
        let screenLocation = CGPoint(x: statusItem.minX + location.x, y: statusItem.minY + location.y)
        try check(!button.contains(screenLocation), "fixture is above the inset button")
        try check(isStatusItemHit(mouseLocation: location, statusItemRect: windowBounds),
                  "upper strip and window edges reach the local toggle handler")
        try check(!shouldDismissPopover(mouseLocation: screenLocation, statusButtonRect: statusItem, panelRect: panel),
                  "upper strip and screen edges do not trigger global outside dismissal")
    }
    for location in [CGPoint(x: -1, y: 28), CGPoint(x: 41, y: 28), CGPoint(x: 20, y: 31)] {
        try check(!isStatusItemHit(mouseLocation: location, statusItemRect: windowBounds),
                  "click just outside the window is not a status-item hit")
        let screenLocation = CGPoint(x: statusItem.minX + location.x, y: statusItem.minY + location.y)
        try check(shouldDismissPopover(mouseLocation: screenLocation, statusButtonRect: statusItem, panelRect: panel),
                  "click outside both the status item and panel dismisses the popover")
    }
    try check(!shouldDismissPopover(mouseLocation: CGPoint(x: -80, y: 810),
                                   statusButtonRect: button, panelRect: panel), "status button click is left to the toggle handler")
    try check(!shouldDismissPopover(mouseLocation: CGPoint(x: -80, y: 600),
                                   statusButtonRect: button, panelRect: panel), "panel click stays inside the popover")
    try check(shouldDismissPopover(mouseLocation: CGPoint(x: 100, y: 600),
                                  statusButtonRect: button, panelRect: panel), "outside click dismisses the popover")
    try check(shouldDismissPopover(mouseLocation: CGPoint(x: -80, y: 810),
                                  statusButtonRect: nil, panelRect: panel), "missing status button does not prevent dismissal")
    try check(!shouldDismissPopover(mouseLocation: CGPoint(x: -80, y: 600),
                                   statusButtonRect: nil, panelRect: panel), "panel hit still works without a status button")

    try check(!shouldSuppressPopoverOpening(mouseDownAt: 10, dismissedAt: nil), "first press opens")
    try check(shouldSuppressPopoverOpening(mouseDownAt: 10, dismissedAt: 10), "same timestamp is suppressed")
    try check(shouldSuppressPopoverOpening(mouseDownAt: 10, dismissedAt: 10.1), "in-flight press cannot reopen after dismissal")
    try check(!shouldSuppressPopoverOpening(mouseDownAt: 10.11, dismissedAt: 10.1), "fresh rapid press after dismissal opens immediately")
    try check(!shouldSuppressPopoverOpening(mouseDownAt: 10, dismissedAt: 10.2), "guard expires after 150 ms")
}

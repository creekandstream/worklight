import CoreGraphics
import Foundation
import WorklightCore

func checkPopoverDismissal() throws {
    let button = CGRect(x: -100, y: 800, width: 40, height: 24)
    let panel = CGRect(x: -300, y: 500, width: 356, height: 298)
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

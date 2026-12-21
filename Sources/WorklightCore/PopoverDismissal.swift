import CoreGraphics
import Foundation

/// The status item's full slot includes clicks exactly on its screen edges.
public func isStatusItemHit(mouseLocation: CGPoint, statusItemRect: CGRect) -> Bool {
    mouseLocation.x >= statusItemRect.minX && mouseLocation.x <= statusItemRect.maxX &&
        mouseLocation.y >= statusItemRect.minY && mouseLocation.y <= statusItemRect.maxY
}

public func shouldDismissPopover(mouseLocation: CGPoint, statusButtonRect: CGRect?, panelRect: CGRect) -> Bool {
    let statusItemHit = statusButtonRect.map { isStatusItemHit(mouseLocation: mouseLocation, statusItemRect: $0) } ?? false
    return !statusItemHit && !panelRect.contains(mouseLocation)
}

/// A mouse down already in flight when the panel was dismissed must not reopen it.
/// A fresh press after the dismissal can open immediately, even within the guard interval.
public func shouldSuppressPopoverOpening(mouseDownAt: TimeInterval, dismissedAt: TimeInterval?) -> Bool {
    guard let dismissedAt = dismissedAt else { return false }
    let elapsed = dismissedAt - mouseDownAt
    return elapsed >= 0 && elapsed <= 0.15
}

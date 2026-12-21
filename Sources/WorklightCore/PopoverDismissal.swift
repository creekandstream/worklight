import CoreGraphics
import Foundation

public func shouldDismissPopover(mouseLocation: CGPoint, statusButtonRect: CGRect?, panelRect: CGRect) -> Bool {
    statusButtonRect?.contains(mouseLocation) != true && !panelRect.contains(mouseLocation)
}

/// A mouse down already in flight when the panel was dismissed must not reopen it.
/// A fresh press after the dismissal can open immediately, even within the guard interval.
public func shouldSuppressPopoverOpening(mouseDownAt: TimeInterval, dismissedAt: TimeInterval?) -> Bool {
    guard let dismissedAt = dismissedAt else { return false }
    let elapsed = dismissedAt - mouseDownAt
    return elapsed >= 0 && elapsed <= 0.15
}

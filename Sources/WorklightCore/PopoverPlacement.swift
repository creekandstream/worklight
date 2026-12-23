import CoreGraphics

/// Horizontal origin for a menu bar dropdown panel anchored to its status item.
/// Aligns the panel's left edge with the status item's left edge (extending right) when it fits on screen;
/// otherwise aligns the panel's right edge with the status item's right edge (extending left),
/// always clamped to `visibleFrame`.
public func popoverHorizontalOrigin(anchor: CGRect, panelWidth: CGFloat, visibleFrame: CGRect) -> CGFloat {
    let preferred = anchor.minX + panelWidth <= visibleFrame.maxX
        ? anchor.minX
        : anchor.maxX - panelWidth
    return max(visibleFrame.minX, min(preferred, visibleFrame.maxX - panelWidth))
}

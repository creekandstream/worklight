import CoreGraphics
import WorklightCore

func checkPopoverPlacement() throws {
    let width: CGFloat = 356
    let primary = CGRect(x: 0, y: 0, width: 1512, height: 944)

    // Room to the right: left-align to the status item's left edge, extending right.
    let midAnchor = CGRect(x: 1140, y: 944, width: 32, height: 24)
    try check(popoverHorizontalOrigin(anchor: midAnchor, panelWidth: width, visibleFrame: primary) == 1140,
              "aligns panel left edge with status item when it fits to the right")

    // Exact right-edge fit stays left-aligned.
    let exactFitAnchor = CGRect(x: primary.maxX - width, y: 944, width: 32, height: 24)
    try check(popoverHorizontalOrigin(anchor: exactFitAnchor, panelWidth: width, visibleFrame: primary) == primary.maxX - width,
              "stays left-aligned when panel right edge exactly reaches visibleFrame.maxX")

    // Overflowing the right edge flips to right-align with the status item's right edge.
    let nearRightAnchor = CGRect(x: 1247, y: 944, width: 42, height: 24)
    try check(popoverHorizontalOrigin(anchor: nearRightAnchor, panelWidth: width, visibleFrame: primary) == nearRightAnchor.maxX - width,
              "flips to right-align with status item when left-aligning would overflow the right edge")

    // Status item extending past the right edge clamps inside visibleFrame.
    let clippedRightAnchor = CGRect(x: 1490, y: 944, width: 32, height: 24)
    try check(popoverHorizontalOrigin(anchor: clippedRightAnchor, panelWidth: width, visibleFrame: primary) == primary.maxX - width,
              "clamps panel right edge to visibleFrame.maxX when status item extends past screen edge")

    // Secondary display to the left (negative coordinates): left-align and right-edge flip.
    let leftDisplay = CGRect(x: -1440, y: 0, width: 1440, height: 900)
    let leftDisplayMid = CGRect(x: -500, y: 900, width: 32, height: 24)
    try check(popoverHorizontalOrigin(anchor: leftDisplayMid, panelWidth: width, visibleFrame: leftDisplay) == -500,
              "left-aligns on a secondary display with negative x coordinates")
    let leftDisplayNearRight = CGRect(x: -200, y: 900, width: 32, height: 24)
    try check(popoverHorizontalOrigin(anchor: leftDisplayNearRight, panelWidth: width, visibleFrame: leftDisplay) == -168 - width,
              "right-aligns near the right edge of a secondary display with negative x coordinates")
    let leftDisplayClippedLeft = CGRect(x: -1450, y: 900, width: 32, height: 24)
    try check(popoverHorizontalOrigin(anchor: leftDisplayClippedLeft, panelWidth: width, visibleFrame: leftDisplay) == leftDisplay.minX,
              "clamps panel left edge to visibleFrame.minX on a secondary display")

    // Secondary display to the right (positive non-zero minX).
    let rightDisplay = CGRect(x: 1512, y: 0, width: 1920, height: 1080)
    let rightDisplayAnchor = CGRect(x: 2800, y: 1080, width: 32, height: 24)
    try check(popoverHorizontalOrigin(anchor: rightDisplayAnchor, panelWidth: width, visibleFrame: rightDisplay) == 2800,
              "left-aligns on a secondary display with positive non-zero minX")

    // Narrow display where panel exceeds visible width clamps to visibleFrame.minX.
    let narrowDisplay = CGRect(x: 100, y: 0, width: 300, height: 600)
    let narrowAnchor = CGRect(x: 250, y: 600, width: 32, height: 24)
    try check(popoverHorizontalOrigin(anchor: narrowAnchor, panelWidth: width, visibleFrame: narrowDisplay) == narrowDisplay.minX,
              "clamps to visibleFrame.minX when display is narrower than panel")
}

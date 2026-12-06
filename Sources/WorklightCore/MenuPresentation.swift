import Foundation

public enum MenuBarTint {
    case template, system, custom
}

public func menuBarTint(for state: State?, customColor: (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat)?) -> MenuBarTint {
    guard state != nil, state != .open else { return .template }
    guard let color = customColor else { return .system }

    func linear(_ channel: CGFloat) -> CGFloat {
        channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
    }

    // Composite translucent sRGB tints over each bar before measuring contrast.
    for bar in [CGFloat(230) / 255, CGFloat(30) / 255] {
        func composite(_ channel: CGFloat) -> CGFloat {
            linear(channel * color.alpha + bar * (1 - color.alpha))
        }
        let foreground = 0.2126 * composite(color.red) + 0.7152 * composite(color.green) + 0.0722 * composite(color.blue)
        let background = linear(bar)
        let ratio = (max(foreground, background) + 0.05) / (min(foreground, background) + 0.05)
        guard ratio >= 3 else { return .template }
    }
    return .custom
}

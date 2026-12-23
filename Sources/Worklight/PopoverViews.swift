import AppKit
import SwiftUI
import WorklightCore

final class PopoverState: ObservableObject {
    @Published var rows: [Row] = []
    @Published var clickableRowIdentities: Set<String> = []
    @Published var usage: [ProviderUsageReading] = []
    @Published var incidents: [UsageProvider: ProviderIncident] = [:]
    @Published var now = Date().timeIntervalSince1970
    @Published var lastUpdatedAt: Double? = nil
    @Published var keepAwakeMode: KeepAwakeMode = .off
}

private struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            usedWidth = max(usedWidth, x + size.width)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(maxWidth, usedWidth), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

private struct InsetCard<Content: View>: View {
    let content: Content
    let hoverable: Bool
    @SwiftUI.State private var isHovered = false

    init(hoverable: Bool = true, @ViewBuilder content: () -> Content) {
        self.hoverable = hoverable
        self.content = content()
    }

    private var hovering: Bool { hoverable && isHovered }

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(hovering ? 0.09 : 0.05))
            )
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(hovering ? 0.15 : 0.08), lineWidth: 0.5)
            )
            .onHover { if hoverable { isHovered = $0 } }
            .animation(.easeOut(duration: 0.12), value: isHovered)
    }
}

/// Subtle hover fill for rows and footer buttons.
private struct HoverHighlight: ViewModifier {
    var cornerRadius: CGFloat = 6
    var tint: Color = .primary
    var restingOpacity: Double = 0
    var hoverOpacity: Double = 0.07
    @SwiftUI.State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(tint.opacity(isHovered ? hoverOpacity : restingOpacity))
            )
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovered)
    }
}

private extension View {
    func hoverHighlight(cornerRadius: CGFloat = 6, tint: Color = .primary,
                        restingOpacity: Double = 0, hoverOpacity: Double = 0.07) -> some View {
        modifier(HoverHighlight(cornerRadius: cornerRadius, tint: tint,
                                restingOpacity: restingOpacity, hoverOpacity: hoverOpacity))
    }
}

/// Reset-credit badge colors with readable contrast in both appearances.
private func resetBadgeColors(dark: Bool) -> (text: Color, fill: Color) {
    dark
        ? (Color(red: 0.376, green: 0.647, blue: 0.980), Color(red: 0.376, green: 0.647, blue: 0.980).opacity(0.20))
        : (Color(red: 0.07, green: 0.25, blue: 0.62), Color(red: 0.145, green: 0.388, blue: 0.922).opacity(0.14))
}

private struct UsageProgressBar: View {
    let remaining: Int
    let tint: Color
    var height: CGFloat = 3.5

    var body: some View {
        GeometryReader { geo in
            let fraction = max(0, min(1, Double(remaining) / 100.0))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.10))
                if fraction > 0 {
                    Capsule()
                        .fill(tint)
                        .frame(width: max(height, geo.size.width * fraction))
                }
            }
        }
        .frame(height: height)
    }
}

struct WorklightPopover: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var state: PopoverState
    let settings: Settings
    let icon: (Agent) -> NSImage
    let focus: (Row) -> Void
    let setKeepAwake: (KeepAwakeMode) -> Void
    let refreshExpiredProvider: (UsageProvider) -> Void
    let refresh: () -> Void
    let openSettings: () -> Void
    let openStatusPage: (URL) -> Void
    let quit: () -> Void
    var maxScrollHeight: CGFloat = 680

    private var partitionedRows: PartitionedAgentRows {
        partitionAgentRows(state.rows)
    }

    private var contentHeight: CGFloat {
        let partitioned = partitionedRows
        var height: CGFloat = 20 // top/bottom padding
        // Agents section header
        height += 20
        if partitioned.active.isEmpty && partitioned.available.isEmpty {
            height += 38
        } else {
            if !partitioned.active.isEmpty {
                height += partitioned.active.reduce(0) { sum, row in
                    sum + (row.task?.isEmpty == false ? 56 : 42)
                }
            }
            if !partitioned.available.isEmpty {
                let chipRows = max(1, (partitioned.available.count + 2) / 3)
                height += CGFloat(chipRows) * 30 + (partitioned.active.isEmpty ? 0 : 6)
            }
        }
        if !state.usage.isEmpty {
            height += 28 // section spacing + Usage header
            for reading in state.usage {
                if isExpiredUsageReading(reading) {
                    height += 42
                } else {
                    let headerDetail = providerHeaderDetail(for: reading)
                    let sections = reading.sections(now: state.now, includeDetailRow: headerDetail == nil)
                    var cardHeight: CGFloat = 34 // header + vertical padding
                    for (idx, section) in sections.enumerated() {
                        if idx > 0 { cardHeight += 10 }
                        if section.title?.isEmpty == false { cardHeight += 16 }
                        for layoutRow in section.layoutRows {
                            switch layoutRow {
                            case .pair:
                                cardHeight += 28
                            case .single(let entry):
                                cardHeight += entry.row.remaining != nil ? 28 : 18
                            }
                        }
                    }
                    height += cardHeight + 6
                }
            }
        }
        // Keep Mac awake card + spacing
        height += 52 + (state.usage.isEmpty ? 0 : 6)
        return min(maxScrollHeight, height)
    }

    private func progressBarColor(for tone: QuotaTone) -> Color {
        switch tone {
        case .healthy:
            return colorScheme == .dark
                ? Color(red: 0.22, green: 0.78, blue: 0.42)
                : Color(red: 0.14, green: 0.68, blue: 0.34)
        case .low:
            return colorScheme == .dark
                ? Color(red: 0.96, green: 0.65, blue: 0.14)
                : Color(red: 0.85, green: 0.51, blue: 0.0)
        case .depleted:
            return colorScheme == .dark
                ? Color(red: 1.0, green: 0.35, blue: 0.32)
                : Color(red: 0.88, green: 0.23, blue: 0.20)
        }
    }

    private var availableDotColor: Color {
        colorScheme == .dark
            ? Color(red: 0.20, green: 0.83, blue: 0.41)
            : Color(red: 0.14, green: 0.70, blue: 0.33)
    }

    private func usageTooltip(for row: UsageRow) -> String {
        row.fullTooltip
    }

    private func usageAccessibilityLabel(for entry: UsageRowEntry) -> String {
        var parts = [entry.name]
        if let remaining = entry.row.remaining {
            parts.append("\(remaining)% remaining")
        }
        let tip = entry.row.fullTooltip
        if !tip.isEmpty {
            parts.append(tip)
        } else if !entry.row.text.isEmpty {
            parts.append(entry.row.text)
        }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder
    private func sectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 10.5, weight: .semibold))
            .tracking(0.4)
            .foregroundColor(.secondary)
            .padding(.horizontal, 3)
    }

    @ViewBuilder
    private func pairedUsageCell(for entry: UsageRowEntry) -> some View {
        let resetLabel = entry.row.compactResetText(now: state.now)
        let tone = quotaTone(remaining: entry.row.remaining)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(compactWindowLabel(entry.name))
                    .font(.system(size: 11, weight: .regular))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                if let remaining = entry.row.remaining {
                    Text("\(remaining)%")
                        .font(.system(size: 11.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundColor(.primary)
                        .lineLimit(1)
                }
                Spacer(minLength: 2)
                if !resetLabel.isEmpty {
                    Text(resetLabel)
                        .font(.system(size: 10.5))
                        .monospacedDigit()
                        .foregroundColor(.secondary.opacity(0.8))
                        .lineLimit(1)
                }
            }
            if let remaining = entry.row.remaining {
                UsageProgressBar(remaining: remaining, tint: progressBarColor(for: tone), height: 3.5)
            } else {
                Capsule()
                    .fill(Color.primary.opacity(0.06))
                    .frame(height: 3.5)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(usageTooltip(for: entry.row))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(usageAccessibilityLabel(for: entry))
    }

    @ViewBuilder
    private func singleUsageRow(for entry: UsageRowEntry) -> some View {
        if let remaining = entry.row.remaining {
            let resetLabel = entry.row.compactResetText(now: state.now)
            let tone = quotaTone(remaining: remaining)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(entry.name)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                    Text("\(remaining)%")
                        .font(.system(size: 11.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if !resetLabel.isEmpty {
                        Text(resetLabel)
                            .font(.system(size: 10.5))
                            .monospacedDigit()
                            .foregroundColor(.secondary.opacity(0.8))
                            .lineLimit(1)
                    }
                }
                UsageProgressBar(remaining: remaining, tint: progressBarColor(for: tone), height: 3.5)
            }
            .help(usageTooltip(for: entry.row))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(usageAccessibilityLabel(for: entry))
        } else {
            HStack(spacing: 8) {
                Text(entry.name)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(entry.row.text)
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundColor(.primary)
                    .lineLimit(1)
            }
            .help(usageTooltip(for: entry.row))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(usageAccessibilityLabel(for: entry))
        }
    }

    private func rowStatusText(for row: Row) -> String {
        switch row.state {
        case .waiting:
            return row.waitReason ?? "Needs you"
        case .done:
            return "Done"
        case .working, .open:
            return row.state.label
        }
    }

    @ViewBuilder
    private func activeRowContent(for row: Row, isClickable: Bool) -> some View {
        let title = agentRowTitle(for: row)
        let providerSuffix = agentRowProviderSuffix(for: row)
        let statusTint = row.state == .working || row.state == .waiting
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
                    .frame(width: 24, height: 24)
                Image(nsImage: icon(row.agent))
                    .resizable()
                    .frame(width: 15, height: 15)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .layoutPriority(1)
                    if let branch = row.branch, !branch.isEmpty {
                        Text(branch)
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.primary.opacity(0.08)))
                    }
                }
                if let task = row.task, !task.isEmpty {
                    Text(task)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(task)
                }
                HStack(spacing: 5) {
                    Circle()
                        .fill(Color(nsColor: settings.rowTint(for: row.state)))
                        .frame(width: 7, height: 7)
                    Text(rowStatusText(for: row))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if let suffix = providerSuffix {
                        Text(suffix)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .layoutPriority(1)
                    }
                }
            }
            Spacer(minLength: 4)
            if row.state == .done || (row.state == .working && settings.defaults.bool(forKey: "timer")) {
                Text(row.state == .done
                     ? relativeDoneTime(from: row.enteredAt, now: state.now)
                     : elapsed(state.now - row.enteredAt))
                    .monospacedDigit()
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            if isClickable {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.secondary.opacity(0.65))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .hoverHighlight(cornerRadius: statusTint ? 0 : 8,
                        tint: statusTint ? Color(nsColor: settings.rowTint(for: row.state)) : .primary,
                        restingOpacity: statusTint ? 0.10 : 0, hoverOpacity: statusTint ? 0.15 : 0.07)
    }

    @ViewBuilder
    private func availableAppChip(for row: Row, isClickable: Bool) -> some View {
        let chipLabel = availableAppChipTitle(for: row)
        let content = HStack(spacing: 5) {
            Circle()
                .fill(availableDotColor)
                .frame(width: 6, height: 6)
            Image(nsImage: icon(row.agent))
                .resizable()
                .frame(width: 13, height: 13)
            Text(chipLabel)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(.primary)
                .lineLimit(1)
            if isClickable {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundColor(.secondary.opacity(0.7))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4.5)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .hoverHighlight(cornerRadius: 7)

        if isClickable {
            Button { focus(row) } label: { content }
                .buttonStyle(.plain)
                .help("Open \(chipLabel)")
        } else {
            content
        }
    }

    @ViewBuilder
    private func incidentBadge(for incident: ProviderIncident) -> some View {
        let badgeColor: Color = incident.severity.isSevere ? .red : .orange
        Button {
            if let url = URL(string: incident.statusPageURL) {
                openStatusPage(url)
            }
        } label: {
            HStack(spacing: 4) {
                Circle()
                    .fill(badgeColor)
                    .frame(width: 6, height: 6)
                Text(incident.severity.badgeLabel)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(badgeColor.opacity(0.16)))
            .foregroundColor(badgeColor)
        }
        .buttonStyle(.plain)
        .help("\(incident.severity.badgeLabel): \(incident.summary)")
    }

    @ViewBuilder
    private func usageCard(for reading: ProviderUsageReading) -> some View {
        if isExpiredUsageReading(reading) {
            InsetCard {
                HStack(spacing: 7) {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 7, height: 7)
                    Text(reading.provider.rawValue)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    Text("Expired")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.orange)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.orange.opacity(0.16)))
                    if let incident = state.incidents[reading.provider] {
                        incidentBadge(for: incident)
                    }
                    Spacer(minLength: 4)
                    Button {
                        refreshExpiredProvider(reading.provider)
                    } label: {
                        HStack(spacing: 3) {
                            Text("Refresh")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(.primary)
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundColor(.primary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.primary.opacity(0.08))
                        )
                        .hoverHighlight(cornerRadius: 6)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
                        )
                    }
                    .buttonStyle(.plain)
                    .help(expiredUsageTooltip(for: reading))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            .help(expiredUsageTooltip(for: reading))
        } else {
            let headerDetail = providerHeaderDetail(for: reading)
            let resetBadge = resetCreditsHeaderBadge(for: reading, now: state.now)
            let sections = reading.sections(now: state.now, includeDetailRow: headerDetail == nil)

            InsetCard {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        Text(reading.provider.rawValue)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(.primary)
                            .lineLimit(1)
                        if let incident = state.incidents[reading.provider] {
                            incidentBadge(for: incident)
                        }
                        Spacer(minLength: 4)
                        if let badge = resetBadge {
                            HStack(spacing: 3) {
                                Image(systemName: "arrow.counterclockwise")
                                    .font(.system(size: 9, weight: .semibold))
                                Text(badge.text)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .lineLimit(1)
                            }
                            .foregroundColor(resetBadgeColors(dark: colorScheme == .dark).text)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(resetBadgeColors(dark: colorScheme == .dark).fill))
                            .help(badge.tooltip)
                        }
                        if let detail = headerDetail {
                            Text(detail)
                                .font(.system(size: 11, weight: .medium))
                                .monospacedDigit()
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                    }

                    ForEach(Array(sections.enumerated()), id: \.offset) { sectionIndex, section in
                        VStack(alignment: .leading, spacing: 5) {
                            if sectionIndex > 0 {
                                Rectangle()
                                    .fill(Color.primary.opacity(0.08))
                                    .frame(height: 0.5)
                                    .padding(.vertical, 1)
                            }
                            if let title = section.title, !title.isEmpty {
                                Text(title)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                            ForEach(Array(section.layoutRows.enumerated()), id: \.offset) { _, layoutRow in
                                switch layoutRow {
                                case .pair(let left, let right):
                                    HStack(alignment: .top, spacing: 10) {
                                        pairedUsageCell(for: left)
                                        pairedUsageCell(for: right)
                                    }
                                case .single(let entry):
                                    singleUsageRow(for: entry)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
        }
    }

    var body: some View {
        let partitioned = partitionedRows
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 11) {
                    // 1. Agents Section
                    VStack(alignment: .leading, spacing: 6) {
                        sectionHeader("Agents")
                        if partitioned.active.isEmpty && partitioned.available.isEmpty {
                            InsetCard {
                                Text("No active agents")
                                    .font(.system(size: 12))
                                    .foregroundColor(.secondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 9)
                            }
                        } else {
                            if !partitioned.active.isEmpty {
                                InsetCard(hoverable: false) {
                                    VStack(spacing: 0) {
                                        ForEach(Array(partitioned.active.enumerated()), id: \.element.identity) { idx, row in
                                            if idx > 0 {
                                                Rectangle()
                                                    .fill(Color.primary.opacity(0.08))
                                                    .frame(height: 0.5)
                                            }
                                            let isClickable = state.clickableRowIdentities.contains(row.identity)
                                            if isClickable {
                                                Button { focus(row) } label: {
                                                    activeRowContent(for: row, isClickable: true)
                                                }
                                                .buttonStyle(.plain)
                                            } else {
                                                activeRowContent(for: row, isClickable: false)
                                            }
                                        }
                                    }
                                }
                            }
                            if !partitioned.available.isEmpty {
                                FlowLayout(spacing: 6) {
                                    ForEach(partitioned.available, id: \.identity) { row in
                                        let isClickable = state.clickableRowIdentities.contains(row.identity)
                                        availableAppChip(for: row, isClickable: isClickable)
                                    }
                                }
                            }
                        }
                    }

                    // 2. Usage Section
                    if !state.usage.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            sectionHeader("Usage")
                            VStack(spacing: 6) {
                                ForEach(state.usage, id: \.provider) { reading in
                                    usageCard(for: reading)
                                }
                            }
                        }
                    }

                    // 3. Keep Mac awake (3-segment control)
                    InsetCard {
                        HStack(spacing: 6) {
                            Image(systemName: state.keepAwakeMode == .off ? "cup.and.saucer" : "cup.and.saucer.fill")
                                .font(.system(size: 13))
                                .foregroundColor(state.keepAwakeMode == .off ? .secondary : .accentColor)
                            Text("Keep Mac awake")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(.primary)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                            Spacer(minLength: 4)
                            Picker("", selection: Binding(
                                get: { state.keepAwakeMode },
                                set: { setKeepAwake($0) }
                            )) {
                                ForEach(KeepAwakeMode.segmentModes, id: \.self) { mode in
                                    Text(mode.segmentTitle).tag(mode)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .controlSize(.small)
                            .frame(width: 162)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                    }
                    .padding(.top, state.usage.isEmpty ? 0 : 6)
                }
                .padding(.horizontal, 12)
                .padding(.top, 11)
                .padding(.bottom, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
            .frame(idealHeight: contentHeight, maxHeight: contentHeight)

            // 4. Footer
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 0.5)
            HStack(spacing: 8) {
                Button(action: refresh) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 3)
                        .hoverHighlight(cornerRadius: 6)
                }
                .buttonStyle(.plain)
                .help("Refresh")
                .accessibilityLabel("Refresh")

                Text(formatPopoverUpdatedLabel(lastUpdatedAt: state.lastUpdatedAt, now: state.now))
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundColor(.secondary.opacity(0.8))
                    .lineLimit(1)

                Spacer()

                Button(action: openSettings) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 3)
                        .hoverHighlight(cornerRadius: 6)
                }
                .buttonStyle(.plain)
                .help("Settings")
                .accessibilityLabel("Settings")

                Button(action: quit) {
                    Text("Quit")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .hoverHighlight(cornerRadius: 6)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.02))
        }
        .frame(width: 356)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
        )
    }
}

private extension Row {
    var identity: String { agent.rawValue + "/" + id }
}

struct WorklightSettingsView: View {
    let settings: Settings
    let authorize: () -> Void
    @SwiftUI.State private var revision = 0

    init(settings: Settings, authorize: @escaping () -> Void) {
        self.settings = settings
        self.authorize = authorize
    }

    private func toggle(_ key: String, title: String, authorizeOnEnable: Bool = false) -> some View {
        Toggle(title, isOn: Binding(get: { settings.defaults.bool(forKey: key) }, set: { value in
            settings.defaults.set(value, forKey: key)
            if value && authorizeOnEnable { authorize() }
            settings.changed?()
            revision += 1
        }))
    }

    var body: some View {
        TabView {
            general.tabItem { Label("General", systemImage: "gearshape") }
            providers.tabItem { Label("Providers", systemImage: "square.grid.2x2") }
        }.padding(16).frame(width: 470, height: 530)
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            revision += 1
        }
    }

    private var general: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                Toggle("Start at Login", isOn: Binding(get: { settings.loginEnabled }, set: { value in
                    settings.setLogin(value); revision += 1
                }))
                toggle("providerStatus", title: "Show provider status incidents")
                Picker("Keep Mac awake", selection: Binding(get: { settings.keepAwakeMode.rawValue }, set: { value in
                    settings.defaults.set(value, forKey: KeepAwakeMode.defaultsKey)
                    settings.changed?(); revision += 1
                })) {
                    Text("Off").tag(KeepAwakeMode.off.rawValue)
                    Text("While agents are working").tag(KeepAwakeMode.working.rawValue)
                    Text("Always").tag(KeepAwakeMode.always.rawValue)
                }
                Picker("Menu-bar display", selection: Binding(get: { settings.mode }, set: { value in
                    settings.defaults.set(value.rawValue, forKey: MenuBarMode.defaultsKey)
                    settings.changed?(); revision += 1
                })) {
                    ForEach(MenuBarMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Divider()
                Group {
                    Text("Notifications").font(.headline)
                    toggle(AlertPreference.needsYou.rawValue, title: "Needs you alerts", authorizeOnEnable: true)
                    toggle(AlertPreference.done.rawValue, title: "Done alerts", authorizeOnEnable: true)
                    Divider()
                    Text("Quota alerts").font(.headline)
                    toggle(AlertPreference.lowQuota.rawValue, title: "Low quota (10% or less)", authorizeOnEnable: true)
                    toggle(AlertPreference.quotaReset.rawValue, title: "Quota window resets", authorizeOnEnable: true)
                }
                Divider()
                HStack {
                    Button("Check for Updates", action: settings.updateVersion)
                    Spacer()
                    Text("Worklight " + settings.version).foregroundColor(.secondary)
                }
                LegacyOptionsButton(settings: settings).frame(height: 28)
                Button(action: settings.openSupport) {
                    Label("Support Worklight", systemImage: "heart")
                }
                .controlSize(.small)
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(OverlayScrollbarsConfigurator())
            .id(revision)
        }
        .scrollIndicators(.automatic)
    }

    private var providers: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Usage polling").font(.headline)
                toggle("usage", title: "Show usage")
                ForEach(UsageProvider.allCases, id: \.self) { provider in
                    Toggle(provider.rawValue, isOn: Binding(get: { settings.providerEnabled(provider) }, set: { value in
                        settings.setProvider(provider, enabled: value); revision += 1
                    })).disabled(!settings.defaults.bool(forKey: "usage"))
                }
                Divider()
                Text("Connect agents").font(.headline)
                ForEach(HookProvider.allCases, id: \.self) { provider in
                    let status = settings.connectionStatus(provider)
                    HStack {
                        VStack(alignment: .leading) {
                            Text(provider.agent.rawValue)
                            Text(status).font(.caption).foregroundColor(.secondary)
                        }
                        Spacer()
                        Button(status == "Connected" ? "Disconnect" : "Connect") {
                            settings.toggleConnection(provider); revision += 1
                        }.disabled(status == "Not installed" || status == "Couldn’t read config")
                    }
                }
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(OverlayScrollbarsConfigurator())
            .id(revision)
        }
        .scrollIndicators(.automatic)
    }
}

private struct OverlayScrollbarsConfigurator: NSViewRepresentable {
    final class ProbeView: NSView {
        private var observer: NSObjectProtocol?

        deinit {
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            configure()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if observer == nil {
                observer = NotificationCenter.default.addObserver(
                    forName: NSScroller.preferredScrollerStyleDidChangeNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    self?.configure()
                }
            }
            configure()
        }

        override func layout() {
            super.layout()
            apply()
        }

        func configure() {
            apply()
            DispatchQueue.main.async { [weak self] in
                self?.apply()
            }
        }

        private func apply() {
            guard let scrollView = enclosingScrollView else { return }
            if scrollView.scrollerStyle != .overlay {
                scrollView.scrollerStyle = .overlay
            }
            if !scrollView.autohidesScrollers {
                scrollView.autohidesScrollers = true
            }
        }
    }

    func makeNSView(context: NSViewRepresentableContext<Self>) -> ProbeView {
        ProbeView(frame: .zero)
    }

    func updateNSView(_ nsView: ProbeView, context: NSViewRepresentableContext<Self>) {
        nsView.configure()
    }
}

// Preserve the existing sound, quiet-hours, color and display preferences.
private struct LegacyOptionsButton: NSViewRepresentable {
    let settings: Settings

    func makeNSView(context: NSViewRepresentableContext<Self>) -> NSPopUpButton {
        NSPopUpButton(frame: .zero, pullsDown: true)
    }

    func updateNSView(_ view: NSPopUpButton, context: NSViewRepresentableContext<Self>) {
        let menu = settings.menu()
        let existing = menu.items
        for item in existing where ["Connect agents", "Start at login", "Support Worklight", "Check for Updates", "Quit Worklight"].contains(item.title)
            || item.title.hasPrefix("Worklight ") || item.title.hasPrefix("Keep Mac awake") {
            menu.removeItem(item)
        }
        menu.insertItem(NSMenuItem(title: "Appearance and sound…", action: nil, keyEquivalent: ""), at: 0)
        view.menu = menu
    }
}

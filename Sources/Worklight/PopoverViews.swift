import AppKit
import SwiftUI
import WorklightCore

final class PopoverState: ObservableObject {
    @Published var rows: [Row] = []
    @Published var clickableRowIdentities: Set<String> = []
    @Published var usage: [ProviderUsageReading] = []
    @Published var incidents: [UsageProvider: ProviderIncident] = [:]
    @Published var now = Date().timeIntervalSince1970
    @Published var keepAwakeMode: KeepAwakeMode = .off
}

private struct UsageProgressBar: View {
    let remaining: Int
    let tint: Color
    var height: CGFloat = 5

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
    @ObservedObject var state: PopoverState
    let settings: Settings
    let icon: (Agent) -> NSImage
    let focus: (Row) -> Void
    let toggleKeepAwake: () -> Void
    let refresh: () -> Void
    let openSettings: () -> Void
    let openStatusPage: (URL) -> Void
    let quit: () -> Void
    var maxScrollHeight: CGFloat = 620

    private var contentHeight: CGFloat {
        let jobs = state.rows.isEmpty ? 42 : state.rows.reduce(0) { sum, row in
            sum + (row.task?.isEmpty == false ? 60 : 44)
        }
        let usage = state.usage.reduce(0) { total, reading in
            let sections = reading.sections(now: state.now)
            let rowsHeight = sections.reduce(0) { sectionSum, section in
                let titleHeight = (section.title?.isEmpty == false) ? 16 : 0
                let itemsHeight = section.layoutRows.reduce(0) { sum, layoutRow in
                    switch layoutRow {
                    case .pair:
                        return sum + 28
                    case .single(let entry):
                        return sum + (entry.row.remaining != nil ? 28 : 18)
                    }
                }
                return sectionSum + titleHeight + itemsHeight
            }
            let creditsHeight = reading.resetCredits != nil ? 18 : 0
            return total + 26 + rowsHeight + creditsHeight
        }
        return min(maxScrollHeight, CGFloat(48 + jobs + (state.usage.isEmpty ? 0 : 28 + usage)))
    }

    private var keepAwakeBadge: String {
        switch state.keepAwakeMode {
        case .off: return "Off"
        case .working: return "While working"
        case .always: return "On"
        }
    }

    private func headroomColor(for remaining: Int) -> Color {
        if remaining < 15 { return .red }
        if remaining <= 30 { return .orange }
        return Color.green.opacity(0.70)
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
    private func pairedUsageCell(for entry: UsageRowEntry) -> some View {
        let resetLabel = entry.row.compactResetText(now: state.now)
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(compactWindowLabel(entry.name))
                    .font(.caption2.weight(.medium))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                if let remaining = entry.row.remaining {
                    Text("\(remaining)%")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundColor(.primary)
                        .lineLimit(1)
                }
                Spacer(minLength: 2)
                if !resetLabel.isEmpty {
                    Text(resetLabel)
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
            if let remaining = entry.row.remaining {
                UsageProgressBar(remaining: remaining, tint: headroomColor(for: remaining), height: 4)
            } else {
                Capsule()
                    .fill(Color.primary.opacity(0.06))
                    .frame(height: 4)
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
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(entry.name)
                        .font(.caption2.weight(.medium))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                    Text("\(remaining)%")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if !resetLabel.isEmpty {
                        Text(resetLabel)
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }
                UsageProgressBar(remaining: remaining, tint: headroomColor(for: remaining), height: 4)
            }
            .help(usageTooltip(for: entry.row))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(usageAccessibilityLabel(for: entry))
        } else {
            HStack(spacing: 8) {
                Text(entry.name)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(entry.row.text)
                    .font(.caption.weight(.medium))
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
            return "Done · \(relativeDoneTime(from: row.enteredAt, now: state.now))"
        case .working, .open:
            return row.state.label
        }
    }

    @ViewBuilder
    private func rowContent(for row: Row, isClickable: Bool) -> some View {
        HStack(spacing: 10) {
            Image(nsImage: icon(row.agent)).resizable().frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(row.project.isEmpty ? row.agent.rawValue : row.project)
                        .fontWeight(.medium)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .layoutPriority(1)
                    if let branch = row.branch, !branch.isEmpty {
                        Text(branch)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.secondary.opacity(0.14)))
                    }
                }
                if let task = row.task, !task.isEmpty {
                    Text(task)
                        .font(.caption)
                        .foregroundColor(.primary.opacity(0.78))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                HStack(spacing: 5) {
                    Circle().fill(Color(nsColor: settings.rowTint(for: row.state)))
                        .frame(width: 7, height: 7)
                    Text(rowStatusText(for: row))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text("· " + row.agent.rawValue)
                        .lineLimit(1)
                        .layoutPriority(1)
                }.font(.caption).foregroundColor(.secondary)
            }
            Spacer(minLength: 4)
            if row.state == .working && settings.defaults.bool(forKey: "timer") {
                Text(elapsed(state.now - row.enteredAt))
                    .monospacedDigit().font(.caption).foregroundColor(.secondary)
            }
            if isClickable {
                Image(systemName: "arrow.up.right").font(.caption).foregroundColor(.secondary)
            }
        }.contentShape(Rectangle()).padding(.vertical, 3)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Agents").font(.headline)
                    if state.rows.isEmpty {
                        Text("No active agents").foregroundColor(.secondary).padding(.vertical, 6)
                    }
                    ForEach(state.rows, id: \.identity) { row in
                        let isClickable = state.clickableRowIdentities.contains(row.identity)
                        if isClickable {
                            Button { focus(row) } label: {
                                rowContent(for: row, isClickable: true)
                            }.buttonStyle(.plain)
                        } else {
                            rowContent(for: row, isClickable: false)
                        }
                    }
                    if !state.usage.isEmpty {
                        Divider()
                        Text("Usage").font(.headline)
                        ForEach(state.usage, id: \.provider) { reading in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 6) {
                                    Text(reading.provider.rawValue)
                                        .font(.subheadline.weight(.semibold))
                                    if let incident = state.incidents[reading.provider] {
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
                                                    .font(.caption2.weight(.semibold))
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
                                }
                                ForEach(Array(reading.sections(now: state.now).enumerated()), id: \.offset) { sectionIndex, section in
                                    if let title = section.title, !title.isEmpty {
                                        Text(title)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                            .padding(.top, sectionIndex == 0 ? 0 : 2)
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
                                if let credits = reading.resetCredits {
                                    HStack(spacing: 5) {
                                        Image(systemName: "arrow.counterclockwise.circle.fill")
                                            .font(.caption2)
                                            .foregroundColor(.accentColor)
                                        Text(credits.summary(now: state.now))
                                            .font(.caption2)
                                            .monospacedDigit()
                                            .foregroundColor(.primary.opacity(0.85))
                                            .lineLimit(1)
                                    }
                                }
                            }
                        }
                    }
                }.padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
            }.scrollIndicators(.hidden).frame(idealHeight: contentHeight, maxHeight: contentHeight)
            Divider()
            Button(action: toggleKeepAwake) {
                HStack(spacing: 8) {
                    Image(systemName: state.keepAwakeMode == .off ? "cup.and.saucer" : "cup.and.saucer.fill")
                        .foregroundColor(state.keepAwakeMode == .off ? .secondary : .accentColor)
                    Text("Keep Mac awake")
                        .fontWeight(state.keepAwakeMode == .off ? .regular : .medium)
                        .lineLimit(1)
                    Spacer()
                    Text(keepAwakeBadge)
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(
                            Capsule().fill(state.keepAwakeMode == .off
                                           ? Color.secondary.opacity(0.18)
                                           : Color.accentColor.opacity(0.2))
                        )
                        .foregroundColor(state.keepAwakeMode == .off ? .secondary : .accentColor)
                }
                .contentShape(Rectangle())
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
            }.buttonStyle(.plain)
            Divider()
            HStack(spacing: 12) {
                Button(action: refresh) {
                    Image(systemName: "arrow.clockwise")
                }
                .help("Refresh")
                .accessibilityLabel("Refresh")
                Spacer()
                Button(action: openSettings) {
                    Image(systemName: "gearshape")
                }
                .help("Settings")
                .accessibilityLabel("Settings")
                Button("Quit", action: quit)
                    .foregroundColor(.primary)
            }.buttonStyle(.borderless).padding(.horizontal, 12).padding(.vertical, 10)
        }.frame(width: 356)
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
        }.padding(16).frame(width: 470, height: 515)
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
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .id(revision)
        }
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
            .id(revision)
        }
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
        for item in existing where ["Connect agents", "Start at login", "Check for Updates", "Quit Worklight"].contains(item.title)
            || item.title.hasPrefix("Worklight ") || item.title.hasPrefix("Keep Mac awake") {
            menu.removeItem(item)
        }
        menu.insertItem(NSMenuItem(title: "Appearance and sound…", action: nil, keyEquivalent: ""), at: 0)
        view.menu = menu
    }
}

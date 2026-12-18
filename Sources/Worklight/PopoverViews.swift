import AppKit
import SwiftUI
import WorklightCore

final class PopoverState: ObservableObject {
    @Published var rows: [Row] = []
    @Published var usage: [ProviderUsageReading] = []
    @Published var now = Date().timeIntervalSince1970
}

struct WorklightPopover: View {
    @ObservedObject var state: PopoverState
    let settings: Settings
    let icon: (Agent) -> NSImage
    let focus: (Row) -> Void
    let refresh: () -> Void
    let openSettings: () -> Void
    let quit: () -> Void

    private var contentHeight: CGFloat {
        let jobs = max(1, state.rows.count) * 49
        let usage = state.usage.reduce(0) { $0 + 32 + $1.rows(now: state.now).count * 20 }
        return min(490, CGFloat(56 + jobs + (state.usage.isEmpty ? 0 : 32 + usage)))
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Active Jobs").font(.headline)
                    if state.rows.isEmpty {
                        Text("No active jobs").foregroundColor(.secondary).padding(.vertical, 8)
                    }
                    ForEach(state.rows, id: \.identity) { row in
                        Button { focus(row) } label: {
                            HStack(spacing: 10) {
                                Image(nsImage: icon(row.agent)).resizable().frame(width: 18, height: 18)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(row.project.isEmpty ? row.agent.rawValue : row.project)
                                        .fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                                    HStack(spacing: 5) {
                                        Circle().fill(Color(nsColor: settings.rowTint(for: row.state)))
                                            .frame(width: 7, height: 7)
                                        Text(row.state == .waiting ? "Needs you" : row.state.label)
                                        Text("· " + row.agent.rawValue)
                                    }.font(.caption).foregroundColor(.secondary)
                                }
                                Spacer(minLength: 4)
                                if row.state == .working && settings.defaults.bool(forKey: "timer") {
                                    Text(elapsed(state.now - row.enteredAt))
                                        .monospacedDigit().font(.caption).foregroundColor(.secondary)
                                }
                                Image(systemName: "arrow.up.right").font(.caption).foregroundColor(.secondary)
                            }.contentShape(Rectangle()).padding(.vertical, 3)
                        }.buttonStyle(.plain)
                    }
                    if !state.usage.isEmpty {
                        Divider()
                        Text("Usage").font(.headline)
                        ForEach(state.usage, id: \.provider) { reading in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(reading.provider.rawValue).fontWeight(.medium)
                                ForEach(Array(reading.rows(now: state.now).enumerated()), id: \.offset) { _, entry in
                                    HStack(spacing: 6) {
                                        Text(entry.name).lineLimit(1)
                                        Spacer(minLength: 4)
                                        if let remaining = entry.row.remaining {
                                            ProgressView(value: Double(remaining), total: 100)
                                                .progressViewStyle(.linear).frame(width: 45)
                                                .tint(remaining <= 10 ? .orange : .accentColor)
                                            Text("\(remaining)%").monospacedDigit()
                                        }
                                        Text(entry.row.text).foregroundColor(.secondary).lineLimit(1)
                                    }.font(.caption).help(entry.row.tooltip ?? "")
                                }
                            }
                        }
                    }
                }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: contentHeight)
            Divider()
            HStack {
                Button("Refresh", action: refresh)
                Spacer()
                Button("Settings…", action: openSettings)
                Button("Quit", action: quit)
            }.buttonStyle(.borderless).padding(12)
        }.frame(width: 332)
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
    }

    private var general: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                Toggle("Start at Login", isOn: Binding(get: { settings.loginEnabled }, set: { value in
                    settings.setLogin(value); revision += 1
                }))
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

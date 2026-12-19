import SwiftUI
import SiftCore
import ServiceManagement

@MainActor
struct Panel: View {
    static let width: CGFloat = 382
    static let height: CGFloat = 546
    let model: Model

    var body: some View {
        VStack(spacing: 14) {
            header
            Group {
                switch model.page {
                case .home: dashboard
                case .health: HealthPage(model: model)
                case .review, .confirm, .receipt: ReviewPage(model: model)
                case .settings: SettingsPage(model: model)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .font(.system(size: 13)).foregroundStyle(Color.ink).tint(Color.tide)
        .padding(16)
        .frame(width: Self.width, height: Self.height)
        .background(Color.canvas)
    }

    private var header: some View {
        HStack(spacing: 8) {
            if model.page == .home {
                Image(systemName: "sparkles").font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 29, height: 29)
                    .background(LinearGradient(colors: [Color(0x12A08D), Color(0x05606B)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 9))
            } else {
                IconButton(symbol: "chevron.left", label: model.page == .confirm ? "Back to selection" : "Back to Sift") {
                    if model.page == .confirm { model.page = .review } else { model.home() }
                }.disabled(model.busy)
            }
            Text(model.title).font(.system(size: model.page == .home ? 20 : 17, weight: .bold, design: .rounded))
            Spacer()
            if model.page == .home {
                IconButton(symbol: "gearshape", label: "Settings") { model.page = .settings }
                IconButton(symbol: "power", label: "Quit Sift") { NSApp.terminate(nil) }
            } else if model.page == .review && !model.scanning {
                IconButton(symbol: "arrow.clockwise", label: "Scan again") { model.start(model.scan) }
            } else if model.page == .health {
                IconButton(symbol: "arrow.clockwise", label: "Refresh readings") { model.refresh() }
                    .disabled(model.refreshing)
            }
        }.frame(height: 30)
    }

    private var dashboard: some View {
        VStack(spacing: 0) {
            StorageBanner(health: model.health)
            Spacer()
            VStack(spacing: 0) {
                Shortcut(symbol: "externaldrive.fill", color: .ocean, title: "Storage cleanup",
                         detail: "Old caches, logs and large downloads") { model.start(.storage) }
                Divider().padding(.leading, 59)
                Shortcut(symbol: "safari.fill", color: .iris, title: "Browser caches",
                         detail: "Keep your logins and browsing history") { model.start(.browser) }
                Divider().padding(.leading, 59)
                Shortcut(symbol: "shield.lefthalf.filled", color: .tide, title: "Download safety",
                         detail: "Check files from the web") { model.start(.safety) }
                Divider().padding(.leading, 59)
                Shortcut(symbol: "waveform.path.ecg", color: .coral, title: "Mac health",
                         detail: "CPU \(percent(model.health?.cpuUsage))   ·   Memory \(percent(model.health?.memoryUsage))") {
                    model.page = .health
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 15)).card()
            Spacer()
            Primary(label: "Scan for cleanup", symbol: "magnifyingglass") { model.start(.cleanup) }
            Text("Review app and browser caches and old logs.")
                .font(.system(size: 11.5)).foregroundStyle(Color.muted).padding(.top, 9)
        }
    }
}

@MainActor
private struct HealthPage: View {
    let model: Model

    var body: some View {
        VStack(spacing: 12) {
            if let h = model.health {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 6) {
                            Circle().fill(Color.tide).frame(width: 7, height: 7)
                            Text("Live readings").fontWeight(.semibold)
                            Spacer()
                            Text("Updated every 5 seconds").captionStyle()
                        }
                        VStack(spacing: 14) {
                            metric("CPU", "Across all cores", h.cpuUsage, .tide)
                            metric("Memory", h.memoryUsed.map { "\(ram($0)) of \(ram(h.memoryTotal)) estimated" } ?? "Unavailable",
                                   h.memoryUsage, .iris)
                            metric("Storage", h.diskAvailable.map { "\(bytes($0)) available" } ?? "Unavailable", h.diskUsage, .ocean)
                        }.padding(15).card()
                        HStack(spacing: 10) {
                            reading("Temperature", h.thermalLabel, "thermometer.medium", .coral)
                            reading("Time awake", duration(h.uptime), "clock", .ocean)
                        }
                        if h.advice.isEmpty {
                            Note(text: "No alerts from the current readings. Check Activity Monitor for details by app.",
                                 symbol: "waveform.path.ecg", tint: .tide)
                        } else {
                            ForEach(h.advice, id: \.self) { Note(text: $0, symbol: "lightbulb", tint: .copper) }
                        }
                    }.padding(1)
                }
                Primary(label: "Open Activity Monitor", symbol: "arrow.up.forward.app") {
                    NSWorkspace.shared.open(URL(filePath: "/System/Applications/Utilities/Activity Monitor.app"))
                }
            } else { ProgressView().padding(60) }
        }
    }

    private func ram(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .memory)
    }

    private func duration(_ t: TimeInterval) -> String {
        let hours = Int(t) / 3600
        return hours > 23 ? "\(hours / 24)d \(hours % 24)h" : "\(hours)h \(Int(t) / 60 % 60)m"
    }

    private func metric(_ title: String, _ detail: String, _ fraction: Double?, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).fontWeight(.semibold)
                Spacer()
                Text(percent(fraction)).font(.system(size: 15, weight: .bold, design: .rounded)).monospacedDigit()
            }
            Meter(value: fraction ?? 0, color: tint)
            Text(detail).captionStyle()
        }
    }

    private func reading(_ title: String, _ value: String, _ icon: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon).foregroundStyle(color).font(.system(size: 12, weight: .medium))
            Text(value).font(.system(size: 17, weight: .semibold, design: .rounded))
        }.frame(maxWidth: .infinity, alignment: .leading).padding(13).card()
    }
}

@MainActor
private struct SettingsPage: View {
    let model: Model
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Open at login", isOn: Binding(
                        get: { model.login == .enabled || model.login == .requiresApproval },
                        set: { model.setLogin($0) }
                    )).fontWeight(.semibold).toggleStyle(.switch).disabled(model.updatingLogin)
                    Text("Keep Sift in the menu bar after you sign in. Scans only run when you start them.").captionStyle()
                    if let error = model.loginError { Text(error).foregroundStyle(Color.coral).font(.caption) }
                    if model.login == .requiresApproval || model.loginError != nil {
                        Button("Open Login Items in System Settings") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }.padding(15).card()
                VStack(alignment: .leading, spacing: 10) {
                    Label("Cleanup and privacy", systemImage: "lock").fontWeight(.semibold)
                    Text("Sift checks files locally. You choose what moves to Trash. Empty Trash in Finder when you’re ready to reclaim space.").captionStyle()
                    Divider()
                    Label("Download safety", systemImage: "shield.lefthalf.filled").fontWeight(.semibold)
                    Text("Checks the top level of Downloads for risky file types and known file matches. It can miss threats and cannot remove an active infection. Keep macOS security updates on.").captionStyle()
                    Text("Uses \(Fingerprints.bundled.count) fixed fingerprints from macOS Malware Families by stuartjash, adapted under CC BY 4.0. A local ClamAV installation adds signature checks.").captionStyle()
                    HStack(spacing: 14) {
                        Link("Data source", destination: URL(string: "https://github.com/stuartjash/macos-malware-kb")!)
                        Link("License", destination: URL(string: "https://creativecommons.org/licenses/by/4.0/")!)
                        Link("Apple security", destination: URL(string: "https://support.apple.com/guide/security/sec469d47bd8/web")!)
                    }.font(.system(size: 12, weight: .medium))
                }.padding(15).card()
                HStack {
                    Text("Sift 1.0").captionStyle()
                    Spacer()
                    Button("Quit Sift") { NSApp.terminate(nil) }.disabled(model.busy)
                }
            }.padding(1)
        }
    }
}

import AppKit
import SwiftUI

struct MenuBarView: View {
    @ObservedObject var monitor: MonitorController
    @ObservedObject var notifications: NotificationService
    @State private var confirmingClear = false
    @State private var showDiagnostics = false
    @State private var showingAbout = false

    private var now: Date { Date() }
    private var statistics: DailyStatistics { DailyStatistics(outages: monitor.outages, date: now) }
    private var todaysGaps: [MonitoringGap] {
        let start = Calendar.current.startOfDay(for: now)
        return monitor.gaps.filter { ($0.end ?? now) >= start }
    }

    var body: some View {
        let statistics = statistics
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("NetWatch").font(.callout.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                Button { showingAbout = true } label: {
                    Image(systemName: "info.circle")
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .accessibilityLabel("About NetWatch").help("About NetWatch")
            }

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 10) {
                    Circle().fill(monitor.status.color).frame(width: 11, height: 11).accessibilityHidden(true)
                    Text(monitor.status.title).font(.system(size: 24, weight: .semibold))
                    Spacer()
                }
                Text(statusSummary).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }

            HStack(alignment: .top) {
                metric("Latency", value: monitor.latencyMS.map { "\(Int($0.rounded())) ms" } ?? "—")
                Spacer()
                metric("Last checked", value: monitor.lastChecked.map(DisplayFormat.time) ?? "Not yet")
            }

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Today's Outages").font(.callout.weight(.semibold))
                    Spacer()
                    Text("\(statistics.outages.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                if statistics.outages.isEmpty {
                    Text("No outages recorded today.").foregroundStyle(.secondary).font(.callout).padding(.vertical, 10)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 11) {
                            ForEach(statistics.outages) { outage in outageRow(outage) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: min(CGFloat(statistics.outages.reduce(0) { $0 + ($1.isInterrupted ? 54 : 34) }), 184))
                }
            }

            if !todaysGaps.isEmpty {
                Label("\(todaysGaps.count) monitoring \(todaysGaps.count == 1 ? "gap" : "gaps") today · excluded from downtime",
                      systemImage: "moon.zzz")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Divider()

            VStack(spacing: 7) {
                statistic("Outages Today", value: "\(statistics.outages.count)")
                statistic("Total Downtime", value: DisplayFormat.duration(statistics.totalDowntime))
                statistic("Longest Outage", value: DisplayFormat.duration(statistics.longestOutage))
            }

            DisclosureGroup("Connection details", isExpanded: $showDiagnostics) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(monitor.detail).fixedSize(horizontal: false, vertical: true)
                    Text("Local path: \(monitor.interface)")
                    ForEach(monitor.results) { result in
                        HStack {
                            Image(systemName: result.succeeded ? "checkmark.circle.fill" : "exclamationmark.circle")
                                .foregroundStyle(result.succeeded ? .green : .orange)
                            Text(result.endpoint)
                            Spacer()
                            Text(result.latencyMS.map { "\(Int($0.rounded())) ms" } ?? "Failed")
                                .monospacedDigit()
                        }
                        .help(result.error ?? "Verified Internet response")
                    }
                    Text("Latency is the median of successful HTTPS probes. Slow means any probe ≥ 1,000 ms. Two rounds confirm loss or recovery.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if !todaysGaps.isEmpty {
                        Divider()
                        ForEach(todaysGaps.prefix(3)) { gap in
                            Text("\(DisplayFormat.time(gap.start)) → \(gap.end.map(DisplayFormat.time) ?? "now"): \(gap.reason)")
                                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Text("Monitoring continues while this panel is closed. Your Mac must be awake.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .font(.caption).padding(.top, 7)
            }
            .font(.caption)

            if let error = monitor.storageError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if notifications.permissionDenied {
                Text("Notifications are off. Enable NetWatch in System Settings → Notifications.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if let error = notifications.errorMessage {
                Text("Notifications: \(error)").font(.caption).foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Button("Probe Now", action: monitor.probeNow)
                    .disabled(monitor.isProbing || monitor.isClearingHistory || monitor.status == .paused)
                Button("Export Log", action: monitor.exportLog).disabled(monitor.isExporting)
                Spacer(minLength: 0)
                Button("Clear History", role: .destructive) { confirmingClear = true }
                    .disabled(monitor.isClearingHistory)
            }
            .controlSize(.small)

            HStack {
                Text(monitor.storageError == nil ? "History saved on this Mac" : "History storage needs attention")
                    .font(.caption2).foregroundStyle(.tertiary)
                Spacer()
                Button("Quit NetWatch") { NSApp.terminate(nil) }
                    .buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
                    .keyboardShortcut("q")
            }
        }
        .padding(18)
        .frame(width: 390)
        .disabled(showingAbout)
        .accessibilityHidden(showingAbout)
        .overlay {
            if showingAbout {
                // A separate sheet window participates in MenuBarExtra's outside-click
                // dismissal. Keep About in this window so Done only removes this layer.
                AboutView { showingAbout = false }
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
                    .onExitCommand { showingAbout = false }
            }
        }
        // MenuBarExtra retains its content when hidden; discard About on normal focus loss.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            showingAbout = false
        }
        .task { await notifications.refreshPermission() }
        .alert("Clear all NetWatch history?", isPresented: $confirmingClear) {
            Button("Cancel", role: .cancel) {}
            Button("Clear History", role: .destructive, action: monitor.clearHistory)
        } message: {
            Text("This removes all saved outages, transitions, and monitoring gaps. Export a CSV first if you need a copy. An ongoing outage will restart its record now.")
        }
        .alert("NetWatch", isPresented: Binding(get: { monitor.errorMessage != nil }, set: { if !$0 { monitor.errorMessage = nil } })) {
            Button("OK") { monitor.errorMessage = nil }
        } message: { Text(monitor.errorMessage ?? "") }
    }

    private func metric(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.callout).monospacedDigit().fontWeight(.medium)
        }
    }

    private func statistic(_ title: String, value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit().fontWeight(.medium)
        }
        .font(.callout)
    }

    private func outageRow(_ outage: Outage) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(timeLabel(outage.start)) – \(outage.recovery.map(timeLabel) ?? (outage.isInterrupted ? "Unknown recovery" : "Ongoing"))")
                    .font(.callout).monospacedDigit().lineLimit(2)
                Spacer(minLength: 10)
                Text(DisplayFormat.duration(outage.duration(asOf: now)))
                    .font(.callout.weight(.medium)).monospacedDigit().fixedSize()
                    .foregroundStyle(outage.isOngoing ? .red : .primary)
            }
            if outage.isInterrupted {
                Text("Observed until \(outage.observedUntil.map(DisplayFormat.time) ?? "—"); recovery unknown.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
        .help("Started: \(outage.start.formatted(date: .abbreviated, time: .standard))\nRecovered: \(outage.recovery.map { $0.formatted(date: .abbreviated, time: .standard) } ?? "Not observed")\nDuration: \(DisplayFormat.duration(outage.duration(asOf: now)))")
    }

    private func timeLabel(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }

    private var statusSummary: String {
        switch monitor.status {
        case .online: return "Internet connection is healthy."
        case .offline: return monitor.results.contains(where: \.succeeded)
            ? "Connection detected. Confirming recovery…" : "Internet connection is unavailable."
        case .degraded:
            if !monitor.results.contains(where: \.succeeded) { return "Connection interrupted. Checking again…" }
            if monitor.results.contains(where: { !$0.succeeded || ($0.latencyMS ?? 0) >= 1_000 }) {
                return "Internet is reachable, but degraded."
            }
            return "Checking connection stability…"
        case .checking: return "Checking your Internet connection…"
        case .paused: return "Monitoring will resume when your Mac wakes."
        }
    }
}

extension ConnectionStatus {
    var color: Color {
        switch self {
        case .online: return .green
        case .offline: return .red
        case .degraded, .checking, .paused: return .yellow
        }
    }
}

import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let monitor = MonitorController()

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        monitor.stop { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct NetWatchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(monitor: delegate.monitor, notifications: delegate.monitor.notifications)
        } label: {
            StatusItemLabel(monitor: delegate.monitor)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct StatusItemLabel: View {
    @ObservedObject var monitor: MonitorController

    var body: some View {
        Text(monitor.status.indicator)
            .accessibilityLabel("NetWatch: \(monitor.status.title)")
            .help("NetWatch — \(monitor.status.title)")
    }
}

import Foundation
import Combine
import UserNotifications

@MainActor
final class NotificationService: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    @Published private(set) var permissionDenied = false
    @Published private(set) var errorMessage: String?
    private let center = UNUserNotificationCenter.current()

    override init() {
        super.init()
        center.delegate = self
    }

    func requestPermission() async {
        do {
            let settings = await center.notificationSettings()
            if settings.authorizationStatus == .notDetermined {
                let granted = try await center.requestAuthorization(options: [.alert, .sound])
                permissionDenied = !granted
            } else {
                permissionDenied = settings.authorizationStatus == .denied
            }
            errorMessage = nil
        } catch { errorMessage = error.localizedDescription }
    }

    func refreshPermission() async {
        let settings = await center.notificationSettings()
        permissionDenied = settings.authorizationStatus == .denied
        if permissionDenied { errorMessage = nil }
    }

    func lost(at date: Date) {
        send(title: "Internet connection lost", body: "Internet connection lost at \(DisplayFormat.time(date)).")
    }

    func restored(_ outage: Outage) {
        guard let recovery = outage.recovery else { return }
        send(title: "Internet restored", body: "Internet restored at \(DisplayFormat.time(recovery)). Outage duration: \(DisplayFormat.duration(outage.duration(asOf: recovery))).")
    }

    private func send(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        Task {
            await refreshPermission()
            guard !permissionDenied else { return }
            do { try await center.add(request); errorMessage = nil }
            catch { errorMessage = error.localizedDescription }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }
}

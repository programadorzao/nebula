import Foundation
import UserNotifications

/// The system notification for "o que você esperava terminou".
@MainActor
final class AwakeNotifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = AwakeNotifier()

    /// nil outside an app bundle, where asking for it would crash.
    private lazy var center: UNUserNotificationCenter? = {
        guard Bundle.main.bundleIdentifier != nil, Bundle.main.bundleURL.pathExtension == "app" else { return nil }
        let center = UNUserNotificationCenter.current()
        // Without a delegate nothing shows while the Nebula is in front.
        if center.delegate == nil { center.delegate = self }
        return center
    }()

    /// macOS only asks the first time; later it just answers.
    func askPermission() async -> Bool {
        guard let center else { return false }
        return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func send(_ text: String) {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = L("Manter acordado")
        content.body = text
        content.sound = .default
        center.add(UNNotificationRequest(identifier: "awake.untilDone", content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}

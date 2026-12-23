import Combine
import Foundation
import UserNotifications
import UIKit

@MainActor
final class NotificationService: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    @Published var deviceToken: String?
    var onAcknowledge: ((String) -> Void)?
    var onExtensionResponse: ((String, Bool) -> Void)?
    var onOpenMorningReport: (() -> Void)?

    func configure() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let awake = UNNotificationAction(identifier: "ACKNOWLEDGE", title: "I'm Awake", options: [.foreground])
        let approve = UNNotificationAction(identifier: "APPROVE_EXTENSION", title: "Approve +15", options: [.foreground])
        let decline = UNNotificationAction(identifier: "DECLINE_EXTENSION", title: "Decline", options: [.destructive])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "CURFEW_MISSED", actions: [awake], intentIdentifiers: []),
            UNNotificationCategory(identifier: "EXTENSION_REQUEST", actions: [approve, decline], intentIdentifiers: []),
            UNNotificationCategory(identifier: "morning_report", actions: [], intentIdentifiers: [])
        ])
    }

    func scheduleDemoMorningReport(title: String, body: String, nightDate: String) async {
        await requestAuthorization()
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = "morning_report"
        content.userInfo = [
            "type": "morning_report",
            "night_date": nightDate
        ]
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 2, repeats: false)
        let request = UNNotificationRequest(identifier: "porchlight.demo.morning-report", content: content, trigger: trigger)
        try? await UNUserNotificationCenter.current().add(request)
    }

    func requestAuthorization() async {
        let center = UNUserNotificationCenter.current()
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge, .timeSensitive])
        await MainActor.run {
            UIApplication.shared.registerForRemoteNotifications()
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let info = response.notification.request.content.userInfo
        let type = info["type"] as? String
        let category = response.notification.request.content.categoryIdentifier
        if type == "morning_report" || category == "morning_report" {
            onOpenMorningReport?()
            return
        }
        switch response.actionIdentifier {
        case "ACKNOWLEDGE":
            if let nightId = info["night_id"] as? String { onAcknowledge?(nightId) }
        case "APPROVE_EXTENSION":
            if let requestId = info["request_id"] as? String { onExtensionResponse?(requestId, true) }
        case "DECLINE_EXTENSION":
            if let requestId = info["request_id"] as? String { onExtensionResponse?(requestId, false) }
        default:
            break
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        let token = deviceToken.map { String(format: "%02.2hhx", $0) }.joined()
        NotificationCenter.default.post(name: .porchlightDeviceToken, object: token)
    }
}

extension Notification.Name {
    static let porchlightDeviceToken = Notification.Name("porchlightDeviceToken")
}

import Foundation
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    @Published var demoMode: Bool
    @Published var isSignedIn = false
    @Published var role: FamilyRole?
    @Published var family: FamilySnapshot?
    @Published var displayName = ""
    @Published var phoneE164 = ""
    @Published var errorMessage: String?
    @Published var showPaywall = false
    @Published var tonightOverride: String?

    let demo = DemoStore()
    let location = LocationService()
    let notifications = NotificationService()
    let store = StoreKitManager()

    init() {
        demoMode = UserDefaults.standard.object(forKey: "porchlight.demoMode") as? Bool ?? true
        if demoMode {
            isSignedIn = true
            role = .parent
            family = demo.family
        } else if SessionStore.accessToken != nil {
            isSignedIn = true
        }
        notifications.configure()
        notifications.onAcknowledge = { [weak self] nightId in
            Task { await self?.acknowledge(nightId: nightId) }
        }
        notifications.onExtensionResponse = { [weak self] requestId, approve in
            Task { await self?.respondToExtension(requestId: requestId, approve: approve) }
        }
        location.onHeartbeat = { [weak self] sample in
            Task { await self?.sendHeartbeat(sample) }
        }
        NotificationCenter.default.addObserver(forName: .porchlightDeviceToken, object: nil, queue: .main) { [weak self] note in
            guard let token = note.object as? String else { return }
            Task { await self?.registerDevice(token: token) }
        }
    }

    var activeFamily: FamilySnapshot? { demoMode ? demo.family : family }
    var activeRole: FamilyRole { demoMode ? demo.role : (role ?? .parent) }

    func setDemoMode(_ enabled: Bool) {
        demoMode = enabled
        UserDefaults.standard.set(enabled, forKey: "porchlight.demoMode")
        if enabled {
            isSignedIn = true
            role = demo.role
            family = demo.family
        }
    }

    func signInDemo(role: FamilyRole) {
        setDemoMode(true)
        demo.applyRole(role)
        self.role = role
        family = demo.family
        isSignedIn = true
    }

    func signOut() {
        SessionStore.clear()
        isSignedIn = demoMode
        if !demoMode {
            role = nil
            family = nil
        }
    }

    func bootstrapLiveSession() async {
        await store.load()
        await notifications.requestAuthorization()
        location.requestPermissions()
        if demoMode { return }
        await refreshFamily()
    }

    func refreshFamily() async {
        guard !demoMode, let userId = SessionStore.userId else { return }
        do {
            let memberships = try await APIClient.shared.restGet("family_members?user_id=eq.\(userId)&select=*") as? [[String: Any]] ?? []
            guard let membership = memberships.first,
                  let familyId = membership["family_id"] as? String else { return }
            role = (membership["role"] as? String) == "teen" ? .teen : .parent
            let families = try await APIClient.shared.restGet("families?id=eq.\(familyId)&select=*") as? [[String: Any]] ?? []
            guard let row = families.first else { return }
            family = FamilySnapshot(
                id: UUID(uuidString: familyId) ?? UUID(),
                name: row["name"] as? String ?? "Our family",
                homeAddress: row["home_address"] as? String ?? "",
                home: Coordinate(lat: row["home_lat"] as? Double ?? 0, lng: row["home_lng"] as? Double ?? 0),
                geofenceRadiusM: Double(row["geofence_radius_m"] as? Int ?? 150),
                graceMinutes: row["grace_minutes"] as? Int ?? 8,
                timezone: row["timezone"] as? String ?? TimeZone.current.identifier,
                inviteCode: row["invite_code"] as? String ?? "",
                twilioAlertNumber: row["twilio_alert_number"] as? String ?? AppConfig.twilioAlertNumber,
                members: [],
                teens: []
            )
            if role == .teen, let family {
                location.startMonitoring(home: family.home, radius: family.geofenceRadiusM)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func sendHeartbeat(_ sample: HeartbeatSample) async {
        if demoMode {
            demo.heartbeat = sample
            demo.evaluate()
            return
        }
        guard role == .teen else { return }
        _ = try? await APIClient.shared.invoke("heartbeat", body: [
            "lat": sample.coordinate?.lat as Any,
            "lng": sample.coordinate?.lng as Any,
            "heading": sample.heading as Any,
            "speed_mps": sample.speedMps as Any,
            "battery_percent": sample.batteryPercent as Any,
            "location_enabled": sample.locationEnabled,
            "source": "ios"
        ])
    }

    func registerDevice(token: String) async {
        notifications.deviceToken = token
        guard !demoMode else { return }
        _ = try? await APIClient.shared.invoke("register-device", body: [
            "token": token,
            "phone_e164": phoneE164,
            "display_name": displayName
        ])
    }

    func acknowledge(nightId: String) async {
        if demoMode {
            demo.acknowledge()
            return
        }
        _ = try? await APIClient.shared.invoke("acknowledge-alert", body: ["night_id": nightId])
    }

    func respondToExtension(requestId: String, approve: Bool) async {
        if demoMode {
            demo.respondToExtension(approve: approve)
            return
        }
        _ = try? await APIClient.shared.invoke("respond-extension", body: [
            "request_id": requestId,
            "approve": approve
        ])
    }
}

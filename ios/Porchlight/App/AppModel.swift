import Combine
import Foundation
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    @Published var demoMode: Bool
    @Published var isSignedIn = false
    @Published var role: FamilyRole?
    @Published var family: FamilySnapshot?
    @Published var familyBootstrap: FamilyBootstrapState = .idle
    @Published var liveActivityFeedback: String?
    @Published var displayName = ""
    @Published var phoneE164 = ""
    @Published var wakeUpPhoneSaveMessage: String?
    @Published var wakeUpPhoneSaveFailed = false
    @Published var extensionRequestSending = false
    @Published var extensionRequestMessage: String?
    @Published var extensionRequestFailed = false
    @Published var errorMessage: String?
    @Published var pendingConfirmationEmail: String?
    @Published var authSuccessBanner: String?
    @Published var showConfirmationResend = false
    @Published var keepAuthNoticeOnAppear = false
    @Published var showPaywall = false
    @Published var liveStates: [UUID: TeenNightState] = [:]
    @Published var selectedTeenId: UUID?
    @Published var parentTab = 0
    @Published var morningReportPushEnabled = true
    @Published var morningReportTime = MorningReportClock.defaultTime
    @Published var wakeUpReady: Bool
    @Published var contactExported: Bool
    @Published var emergencyBypassConfirmed: Bool
    private var liveActivityUserStopped = false

    let demo = DemoStore()
    let location = LocationService()
    let notifications = NotificationService()
    let store = StoreKitManager()
    let liveActivity = LiveActivityManager()

    init() {
        let configured = AppConfig.isConfigured
        let storedDemoMode = UserDefaults.standard.object(forKey: "porchlight.demoMode") as? Bool
        let liveDefaultApplied = UserDefaults.standard.bool(forKey: "porchlight.liveDefaultApplied")
        let resolvedDemoMode: Bool
        if configured && !liveDefaultApplied {
            resolvedDemoMode = false
            UserDefaults.standard.set(false, forKey: "porchlight.demoMode")
            UserDefaults.standard.set(true, forKey: "porchlight.liveDefaultApplied")
        } else if let storedDemoMode {
            resolvedDemoMode = storedDemoMode
        } else {
            resolvedDemoMode = !configured
        }
        let storedContactExported = UserDefaults.standard.bool(forKey: "porchlight.contactExported")
        let storedBypassConfirmed = UserDefaults.standard.bool(forKey: "porchlight.emergencyBypassConfirmed")
        demoMode = resolvedDemoMode
        contactExported = storedContactExported
        emergencyBypassConfirmed = storedBypassConfirmed
        wakeUpReady = false
        if resolvedDemoMode {
            isSignedIn = true
            role = .parent
            family = demo.family
            phoneE164 = WakeUpPhoneHydration.resolvedPhone(
                profilePhone: nil,
                caregiverPhone: demo.family.caregivers.first(where: { $0.role == "Parent" })?.phoneE164
            )
            morningReportPushEnabled = demo.morningReportPushEnabled
            morningReportTime = demo.morningReportTime
        } else if SessionStore.hasSession {
            isSignedIn = true
            familyBootstrap = .loading
        }
        refreshWakeUpReady()
        notifications.configure()
        notifications.onAcknowledge = { [weak self] nightId in
            Task { await self?.acknowledge(nightId: nightId) }
        }
        notifications.onExtensionResponse = { [weak self] requestId, approve in
            Task { await self?.respondToExtension(requestId: requestId, approve: approve) }
        }
        notifications.onOpenMorningReport = { [weak self] in
            Task { @MainActor in
                self?.openMorningReport()
            }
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
    var familyTimeZoneIdentifier: String {
        activeFamily?.timezone ?? TimeZone.current.identifier
    }
    private var lastFamilyRefreshAt: Date?

    var parentTeens: [TeenProfile] {
        activeFamily?.teens ?? []
    }

    var activeSelectedTeenId: UUID? {
        if demoMode { return demo.selectedTeenId }
        return selectedTeenId ?? parentTeens.first?.id
    }

    func teenState(for teenId: UUID) -> TeenNightState? {
        demoMode ? demo.teenStates[teenId] : liveStates[teenId]
    }

    func destination(for teenId: UUID) -> ResolvedDestination? {
        guard let family = activeFamily,
              let teen = family.teens.first(where: { $0.id == teenId }) else { return nil }
        let now = demoMode ? demo.now : Date()
        return DestinationResolver.resolve(
            now: now,
            teen: teen,
            family: family,
            night: teenState(for: teenId)?.night
        )
    }

    func isTeenHome(_ teenId: UUID) -> Bool {
        if demoMode { return demo.isHome(teenId) }
        guard let state = liveStates[teenId], let destination = destination(for: teenId) else { return false }
        return CurfewEngine.isHome(sample: state.heartbeat, home: destination.coordinate, radius: destination.radiusM)
    }

    func teenDistanceMeters(_ teenId: UUID) -> Double? {
        let coordinate = teenState(for: teenId)?.heartbeat.coordinate
        guard let destination = destination(for: teenId), let coordinate else { return nil }
        return CurfewEngine.distanceMeters(from: coordinate, to: destination.coordinate)
    }

    func sleepRows() -> [SleepReportRow] {
        if demoMode { return demo.sleepReport() }
        return parentTeens.map { teen in
            let state = liveStates[teen.id]
            return SleepReportRow(
                id: teen.id,
                teenName: teen.displayName,
                arrivedAt: state?.night.arrivedAt,
                status: state?.night.status ?? .pending,
                streak: teen.onTimeStreak
            )
        }
    }

    func markContactExported() {
        contactExported = true
        UserDefaults.standard.set(true, forKey: "porchlight.contactExported")
        refreshWakeUpReady()
    }

    func setEmergencyBypassConfirmed(_ confirmed: Bool) {
        emergencyBypassConfirmed = confirmed
        UserDefaults.standard.set(confirmed, forKey: "porchlight.emergencyBypassConfirmed")
        refreshWakeUpReady()
    }

    func clearAuthError() {
        errorMessage = nil
        showConfirmationResend = false
    }

    func clearAuthNotices() {
        clearAuthError()
        authSuccessBanner = nil
        pendingConfirmationEmail = nil
        keepAuthNoticeOnAppear = false
    }

    func clearAuthErrorOnAppear() {
        if keepAuthNoticeOnAppear {
            keepAuthNoticeOnAppear = false
            return
        }
        if pendingConfirmationEmail != nil {
            return
        }
        clearAuthError()
        authSuccessBanner = nil
    }

    func applyAuthFailure(_ error: Error, email: String) {
        if let api = error as? APIError, api.needsConfirmationResend {
            errorMessage = api.errorDescription
            showConfirmationResend = true
            authSuccessBanner = nil
            return
        }
        if let urlError = error as? URLError {
            errorMessage = AuthErrorMapper.networkError(urlError).errorDescription
            showConfirmationResend = false
            return
        }
        errorMessage = error.localizedDescription
        showConfirmationResend = false
    }

    func completeLiveSignIn(session: AuthSession) async {
        guard SessionStore.save(token: session.token, userId: session.userId, refreshToken: session.refreshToken) else {
            errorMessage = "Porchlight could not save your session securely. Try signing in again."
            isSignedIn = false
            return
        }
        pendingConfirmationEmail = nil
        authSuccessBanner = nil
        clearAuthError()
        if demoMode {
            setDemoMode(false)
        }
        isSignedIn = true
        familyBootstrap = .loading
        await refreshFamily()
    }

    func handleAuthCallback(_ url: URL) async {
        guard url.scheme == "porchlight" else { return }
        let hostPath = [url.host, url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: "/")
        guard hostPath == "auth/callback" || url.absoluteString.contains("auth/callback") else { return }

        let params = Self.authCallbackParams(from: url)
        if let rawError = params["error_description"] ?? params["error"] {
            pendingConfirmationEmail = nil
            authSuccessBanner = nil
            showConfirmationResend = false
            errorMessage = AuthErrorMapper.friendlyCallbackError(rawError)
            keepAuthNoticeOnAppear = true
            isSignedIn = SessionStore.hasSession && !demoMode
            return
        }

        if let access = params["access_token"], !access.isEmpty {
            do {
                let userId = try await APIClient.shared.fetchUser(accessToken: access)
                await completeLiveSignIn(session: AuthSession(
                    token: access,
                    refreshToken: params["refresh_token"],
                    userId: userId
                ))
            } catch {
                applyAuthFailure(error, email: pendingConfirmationEmail ?? "")
            }
            return
        }

        if let code = params["code"], !code.isEmpty {
            do {
                let session = try await APIClient.shared.exchangeAuthCode(code)
                await completeLiveSignIn(session: session)
            } catch {
                applyAuthFailure(error, email: pendingConfirmationEmail ?? "")
            }
            return
        }

        pendingConfirmationEmail = nil
        clearAuthError()
        if demoMode {
            demoMode = false
            UserDefaults.standard.set(false, forKey: "porchlight.demoMode")
            family = nil
            role = nil
            liveStates = [:]
        }
        authSuccessBanner = "Email confirmed — sign in to continue."
        keepAuthNoticeOnAppear = true
        isSignedIn = false
    }

    private static func authCallbackParams(from url: URL) -> [String: String] {
        var result: [String: String] = [:]
        if let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems {
            for item in items {
                if let value = item.value {
                    result[item.name] = value
                }
            }
        }
        if let fragment = url.fragment, !fragment.isEmpty {
            for pair in fragment.split(separator: "&") {
                let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
                guard parts.count == 2 else { continue }
                result[parts[0]] = parts[1].removingPercentEncoding ?? parts[1]
            }
        }
        return result
    }

    private func refreshWakeUpReady() {
        wakeUpReady = WakeUpReadiness.isReady(
            contactExported: contactExported,
            emergencyBypassConfirmed: emergencyBypassConfirmed,
            phoneE164: phoneE164
        )
        UserDefaults.standard.set(wakeUpReady, forKey: "porchlight.wakeUpReady")
    }

    var allHomeStreak: Int {
        if demoMode { return demo.family.allHomeStreak }
        if let stored = family?.allHomeStreak, stored > 0 { return stored }
        return parentTeens.map(\.onTimeStreak).min() ?? 0
    }

    func setDemoMode(_ enabled: Bool) {
        clearAuthNotices()
        demoMode = enabled
        UserDefaults.standard.set(enabled, forKey: "porchlight.demoMode")
        if enabled {
            isSignedIn = true
            role = demo.role
            family = demo.family
            phoneE164 = WakeUpPhoneHydration.resolvedPhone(
                profilePhone: nil,
                caregiverPhone: demo.family.caregivers.first(where: { $0.role == "Parent" })?.phoneE164
            )
            morningReportPushEnabled = demo.morningReportPushEnabled
            morningReportTime = demo.morningReportTime
        } else {
            family = nil
            role = nil
            phoneE164 = ""
            liveStates = [:]
            isSignedIn = SessionStore.hasSession
            familyBootstrap = isSignedIn ? .loading : .idle
        }
        refreshWakeUpReady()
    }

    func switchToLiveMode() {
        setDemoMode(false)
        refreshWakeUpReady()
        Task { await bootstrapLiveSession() }
    }

    func openMorningReport() {
        if demoMode {
            demo.applyRole(.parent)
            role = .parent
            family = demo.family
            isSignedIn = true
        }
        parentTab = 1
    }

    func morningReportNotificationBody() -> String {
        let hero = SleepHeroSummary.make(from: sleepRows())
        if hero.kind == .allSafe {
            return "Everyone home safe and on time — tap to view arrival times"
        }
        return "\(hero.title) — tap to view arrival times"
    }

    func sendDemoMorningReportNotification() async {
        let nightDate = demo.teenStates.values.first?.night.nightDate ?? "2026-12-23"
        await notifications.scheduleDemoMorningReport(
            title: "Porchlight Morning Report",
            body: morningReportNotificationBody(),
            nightDate: nightDate
        )
    }

    func saveMorningReportPrefs(enabled: Bool, time: String) async {
        let clock = MorningReportClock.normalized(time)
        morningReportPushEnabled = enabled
        morningReportTime = clock
        if demoMode {
            demo.updateMorningReportPrefs(enabled: enabled, time: clock)
            return
        }
        guard let userId = SessionStore.userId, let familyId = family?.id.uuidString else { return }
        do {
            try await APIClient.shared.restPatch(
                "family_members?user_id=eq.\(userId)&family_id=eq.\(familyId)",
                body: [
                    "morning_report_push_enabled": enabled,
                    "morning_report_time": clock
                ]
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func signInDemo(role: FamilyRole) {
        setDemoMode(true)
        demo.applyRole(role)
        self.role = role
        family = demo.family
        phoneE164 = WakeUpPhoneHydration.resolvedPhone(
            profilePhone: nil,
            caregiverPhone: demo.family.caregivers.first(where: { $0.role == "Parent" })?.phoneE164
        )
        isSignedIn = true
        refreshWakeUpReady()
    }

    func signOut() {
        SessionStore.clear()
        clearAuthNotices()
        isSignedIn = demoMode
        if !demoMode {
            role = nil
            family = nil
            phoneE164 = ""
            familyBootstrap = .idle
            liveActivityFeedback = nil
        }
        refreshWakeUpReady()
    }

    func bootstrapLiveSession() async {
        await store.load()
        await notifications.requestAuthorization()
        location.requestPermissions()
        if demoMode { return }
        await restoreLiveSessionIfNeeded()
        guard isSignedIn else { return }
        await refreshBootstrap()
    }

    func restoreLiveSessionIfNeeded() async {
        guard SessionStore.hasSession else {
            isSignedIn = false
            familyBootstrap = .idle
            return
        }
        isSignedIn = true
        do {
            _ = try await SessionCoordinator.shared.ensureValidAccessToken()
        } catch let error as SessionRenewalError where error.isConfirmedInvalidSession {
            returnToSignIn(message: error.localizedDescription)
        } catch SessionRenewalError.superseded {
            return
        } catch {
            // Keep the stored session on transient, unexpected, or persistence errors.
        }
    }

    func returnToSignIn(message: String) {
        signOut()
        errorMessage = message
        keepAuthNoticeOnAppear = true
    }

    func refreshBootstrap() async {
        await refreshFamily()
    }

    func createFamily(
        name: String,
        address: String,
        coordinate: Coordinate,
        radiusM: Int,
        phoneE164: String?
    ) async throws {
        var body: [String: Any] = [
            "name": name,
            "home_address": address,
            "home_lat": coordinate.lat,
            "home_lng": coordinate.lng,
            "geofence_radius_m": radiusM,
            "display_name": displayName,
            "timezone": TimeZone.current.identifier
        ]
        if let phoneE164, !phoneE164.isEmpty {
            body["phone_e164"] = phoneE164
        } else {
            body["phone_e164"] = NSNull()
        }
        do {
            _ = try await APIClient.shared.invoke("create-family", body: body)
        } catch {
            let message = error.localizedDescription
            if message.localizedCaseInsensitiveContains("already in a family") {
                await refreshFamily()
                if family != nil {
                    errorMessage = nil
                    familyBootstrap = .loaded
                    return
                }
            }
            errorMessage = message
            throw error
        }
        self.phoneE164 = phoneE164 ?? ""
        refreshWakeUpReady()
        await refreshFamily()
        guard family != nil else {
            let message = errorMessage ?? "Family was created, but Porchlight could not load Tonight. Try again."
            errorMessage = message
            throw APIError.message(message)
        }
        errorMessage = nil
        familyBootstrap = .loaded
    }

    func joinFamily(inviteCode: String, role: FamilyRole, phoneE164: String?) async throws {
        var body: [String: Any] = [
            "invite_code": inviteCode,
            "role": role.rawValue,
            "display_name": displayName
        ]
        if let phoneE164, !phoneE164.isEmpty {
            body["phone_e164"] = phoneE164
        } else {
            body["phone_e164"] = NSNull()
        }
        do {
            _ = try await APIClient.shared.invoke("join-family", body: body)
        } catch {
            errorMessage = error.localizedDescription
            throw error
        }
        self.phoneE164 = phoneE164 ?? ""
        refreshWakeUpReady()
        await refreshFamily()
        guard family != nil else {
            let message = errorMessage ?? "Joined the family, but Porchlight could not load Tonight. Try again."
            errorMessage = message
            throw APIError.message(message)
        }
        errorMessage = nil
        familyBootstrap = .loaded
    }

    func refreshFamilyIfNeeded(force: Bool = false) async {
        if !ParentRefreshPolicy.shouldRefresh(lastRefresh: lastFamilyRefreshAt, now: Date(), force: force) {
            return
        }
        await refreshFamily()
    }

    func refreshFamily() async {
        guard !demoMode, let userId = SessionStore.userId else { return }
        lastFamilyRefreshAt = Date()
        if family == nil {
            familyBootstrap = .loading
        }
        do {
            let membershipPayload = try await APIClient.shared.restGet("family_members?user_id=eq.\(userId)&select=*")
            guard let memberships = membershipPayload as? [[String: Any]] else {
                throw APIError.message("Could not read family membership.")
            }
            guard let membership = memberships.first,
                  let familyId = membership["family_id"] as? String else {
                family = nil
                role = nil
                phoneE164 = ""
                refreshWakeUpReady()
                familyBootstrap = .loaded
                return
            }
            role = (membership["role"] as? String) == "teen" ? .teen : .parent
            morningReportPushEnabled = membership["morning_report_push_enabled"] as? Bool ?? true
            morningReportTime = MorningReportClock.normalized(Self.clockValue(membership["morning_report_time"], fallback: MorningReportClock.defaultTime))
            let familiesPayload = try await APIClient.shared.restGet("families?id=eq.\(familyId)&select=*")
            guard let families = familiesPayload as? [[String: Any]], let row = families.first else {
                throw APIError.message("Could not load the family record.")
            }
            let teens = try await loadTeens(familyId: familyId)
            let homes = try await loadHomes(familyId: familyId)
            let caregivers = try await loadCaregivers(familyId: familyId)
            phoneE164 = try await loadWakeUpPhone(userId: userId, caregivers: caregivers)
            refreshWakeUpReady()
            let routes = try await loadRoutes(teenIds: teens.map(\.id))
            let primaryHome = homes.first(where: \.isPrimary)
            family = FamilySnapshot(
                id: UUID(uuidString: familyId) ?? UUID(),
                name: row["name"] as? String ?? "Our family",
                homeAddress: primaryHome?.address ?? row["home_address"] as? String ?? "",
                home: primaryHome?.coordinate ?? Coordinate(lat: Self.doubleValue(row["home_lat"]), lng: Self.doubleValue(row["home_lng"])),
                geofenceRadiusM: primaryHome?.radiusM ?? Self.doubleValue(row["geofence_radius_m"], fallback: 150),
                graceMinutes: row["grace_minutes"] as? Int ?? 8,
                timezone: row["timezone"] as? String ?? TimeZone.current.identifier,
                inviteCode: row["invite_code"] as? String ?? "",
                twilioAlertNumber: row["twilio_alert_number"] as? String ?? AppConfig.twilioAlertNumber,
                members: [],
                teens: teens,
                homeLocations: homes,
                caregivers: caregivers,
                caregiverRoutes: routes,
                allHomeStreak: teens.map(\.onTimeStreak).min() ?? 0
            )
            if selectedTeenId == nil {
                selectedTeenId = teens.first?.id
            }
            try await loadLiveNightStates(familyId: familyId, teens: teens, timezone: family?.timezone ?? TimeZone.current.identifier)
            if role == .teen, let family, let teen = teens.first {
                let night = liveStates[teen.id]?.night
                let destination = DestinationResolver.resolve(now: Date(), teen: teen, family: family, night: night)
                location.startMonitoring(
                    home: destination.coordinate,
                    radius: destination.radiusM,
                    trackingMode: teen.trackingMode,
                    privacyWindowMinutes: teen.privacyWindowMinutes,
                    curfewAt: night?.effectiveCurfew,
                    arrivedAt: night?.arrivedAt,
                    alertOnLeaveAfterArrival: teen.alertOnLeaveAfterArrival
                )
            }
            await refreshLiveActivity()
            refreshWakeUpReady()
            familyBootstrap = .loaded
        } catch let error as SessionRenewalError where error.isConfirmedInvalidSession {
            returnToSignIn(message: error.localizedDescription)
        } catch SessionRenewalError.superseded {
            return
        } catch {
            let message = error.localizedDescription
            errorMessage = message
            refreshWakeUpReady()
            if family == nil {
                familyBootstrap = .failed(message)
            }
        }
    }

    func sendHeartbeat(_ sample: HeartbeatSample) async {
        if demoMode {
            demo.updateHeartbeat(sample, teenId: demo.previewTeenId)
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
            if let teenId = activeSelectedTeenId {
                demo.acknowledge(teenId: teenId)
            }
            return
        }
        _ = try? await APIClient.shared.invoke("acknowledge-alert", body: ["night_id": nightId])
    }

    func respondToExtension(requestId: String, approve: Bool) async {
        if demoMode {
            if let teenId = demo.teens.first(where: { demo.state(for: $0.id).pendingExtension?.id.uuidString == requestId })?.id
                ?? activeSelectedTeenId {
                demo.respondToExtension(teenId: teenId, approve: approve)
            }
            return
        }
        _ = try? await APIClient.shared.invoke("respond-extension", body: [
            "request_id": requestId,
            "approve": approve
        ])
        await refreshFamily()
    }

    func saveCurfews(teenId: UUID, weeknight: String, weekend: String) async {
        if demoMode {
            demo.updateCurfews(teenId: teenId, weeknight: weeknight, weekend: weekend)
            family = demo.family
            return
        }
        do {
            try await APIClient.shared.restPatch(
                "teens?user_id=eq.\(teenId.uuidString)",
                body: [
                    "weeknight_curfew": weeknight,
                    "weekend_curfew": weekend
                ]
            )
            await refreshFamily()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveWakeUpPhone(_ raw: String) async -> Bool {
        wakeUpPhoneSaveFailed = false
        wakeUpPhoneSaveMessage = nil
        if let message = PhoneNumberFormatter.validationMessage(raw) {
            wakeUpPhoneSaveFailed = true
            wakeUpPhoneSaveMessage = message
            return false
        }
        guard let normalized = PhoneNumberFormatter.normalizeE164(raw) else {
            wakeUpPhoneSaveFailed = true
            wakeUpPhoneSaveMessage = PhoneNumberFormatter.invalidMessage
            return false
        }
        if demoMode {
            phoneE164 = normalized
            if let userId = SessionStore.userId.flatMap(UUID.init(uuidString:)),
               let index = demo.family.caregivers.firstIndex(where: { $0.userId == userId }) {
                demo.family.caregivers[index].phoneE164 = normalized
            } else if let index = demo.family.caregivers.firstIndex(where: { $0.role == "Parent" }) {
                demo.family.caregivers[index].phoneE164 = normalized
            }
            family = demo.family
            refreshWakeUpReady()
            wakeUpPhoneSaveMessage = WakeUpPhoneSaveResult.saved(normalized).message
            return true
        }
        guard activeRole == .parent, SessionStore.userId != nil, family != nil else {
            wakeUpPhoneSaveFailed = true
            wakeUpPhoneSaveMessage = "Sign in as a parent to save a wake-up phone."
            return false
        }

        var rpcError: String?
        do {
            _ = try await APIClient.shared.restRpc(
                WakeUpPhoneSaveResult.rpcName,
                body: WakeUpPhoneSaveResult.rpcBody(normalizedPhone: normalized)
            )
        } catch {
            rpcError = error.localizedDescription
        }

        let outcome = WakeUpPhoneSaveResult.outcome(normalizedPhone: normalized, rpcError: rpcError)
        await refreshFamily()
        wakeUpPhoneSaveFailed = !outcome.didSave
        wakeUpPhoneSaveMessage = outcome.message
        if outcome.didSave {
            phoneE164 = normalized
        }
        refreshWakeUpReady()
        return outcome.didSave
    }

    func requestExtension() async {
        extensionRequestFailed = false
        let teenId = SessionStore.userId.flatMap(UUID.init(uuidString:))
        let hasPending = teenId.flatMap { teenState(for: $0)?.pendingExtension?.status == "pending" } ?? false
        guard ExtensionRequestFeedback.canRequest(isSending: extensionRequestSending, hasPending: hasPending) else {
            if hasPending {
                extensionRequestMessage = ExtensionRequestFeedback.pendingMessage
            }
            return
        }
        if demoMode {
            if demo.state(for: demo.previewTeenId).pendingExtension?.status == "pending" {
                extensionRequestMessage = ExtensionRequestFeedback.pendingMessage
                return
            }
            demo.requestExtension(teenId: demo.previewTeenId)
            extensionRequestMessage = ExtensionRequestFeedback.pendingMessage
            return
        }
        extensionRequestSending = true
        extensionRequestMessage = ExtensionRequestFeedback.sendingMessage
        defer { extensionRequestSending = false }
        do {
            _ = try await APIClient.shared.invoke("request-extension")
            await refreshFamilyIfNeeded(force: true)
            extensionRequestMessage = ExtensionRequestFeedback.pendingMessage
        } catch {
            extensionRequestFailed = true
            extensionRequestMessage = error.localizedDescription
        }
    }

    func saveFamilyTimezone(_ identifier: String) async {
        guard TimeZone(identifier: identifier) != nil else {
            errorMessage = "That time zone is not valid."
            return
        }
        if demoMode {
            demo.family.timezone = identifier
            family = demo.family
            return
        }
        guard activeRole == .parent, let familyId = family?.id.uuidString else { return }
        do {
            try await APIClient.shared.restPatch(
                "families?id=eq.\(familyId)",
                body: ["timezone": identifier]
            )
            await refreshFamily()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @discardableResult
    func saveTonightOverride(teenId: UUID, clock: String?) async -> Bool {
        if demoMode {
            demo.setTonightOverride(clock, teenId: teenId)
            return true
        }
        guard let family else { return false }
        errorMessage = nil
        let nightDate = CurfewEngine.nightDate(now: Date(), timeZone: TimeZone(identifier: family.timezone) ?? .current)
        do {
            if let clock {
                try await APIClient.shared.restUpsert(
                    "curfew_overrides?on_conflict=teen_id,night_date",
                    body: [
                        "teen_id": teenId.uuidString,
                        "night_date": nightDate,
                        "curfew_time": clock,
                        "created_by": SessionStore.userId ?? ""
                    ]
                )
            } else {
                try await APIClient.shared.restDelete(
                    "curfew_overrides?teen_id=eq.\(teenId.uuidString)&night_date=eq.\(nightDate)"
                )
            }
            await refreshFamily()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func saveTeenSafety(teenId: UUID, trackingMode: TrackingMode, privacyWindowMinutes: Int, alertOnLeaveAfterArrival: Bool) async {
        if demoMode {
            demo.updateTeenSafety(
                teenId: teenId,
                trackingMode: trackingMode,
                privacyWindowMinutes: privacyWindowMinutes,
                alertOnLeaveAfterArrival: alertOnLeaveAfterArrival
            )
            family = demo.family
            return
        }
        do {
            try await APIClient.shared.restPatch(
                "teens?user_id=eq.\(teenId.uuidString)",
                body: [
                    "tracking_mode": trackingMode.rawValue,
                    "privacy_window_minutes": privacyWindowMinutes,
                    "alert_on_leave_after_arrival": alertOnLeaveAfterArrival
                ]
            )
            await refreshFamily()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveDefaultHome(teenId: UUID?, homeId: UUID?) async {
        if parentTeens.isEmpty {
            await saveFamilyDefaultHome(homeId: homeId)
            return
        }
        guard let teenId else {
            errorMessage = "Choose a teen before changing that teen's default home."
            return
        }
        if demoMode {
            demo.setDefaultHome(teenId: teenId, homeId: homeId)
            family = demo.family
            return
        }
        do {
            var body: [String: Any] = [:]
            if let homeId {
                body["default_home_location_id"] = homeId.uuidString
            } else {
                body["default_home_location_id"] = NSNull()
            }
            try await APIClient.shared.restPatch(
                "teens?user_id=eq.\(teenId.uuidString)",
                body: body
            )
            await refreshFamily()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// With zero teens, Default home is the family's primary `home_locations` row.
    /// With one or more teens, Default home stays on `teens.default_home_location_id`.
    func saveFamilyDefaultHome(homeId: UUID?) async {
        guard let homeId else {
            errorMessage = "Choose a default home."
            return
        }
        if demoMode {
            demo.setPrimaryHome(homeId: homeId)
            family = demo.family
            errorMessage = nil
            return
        }
        guard let familyId = family?.id.uuidString else { return }
        let currentPrimaryId = family?.homeLocations.first(where: \.isPrimary)?.id
        let order = DefaultHomePersistence.primarySwitchOrder(currentPrimaryId: currentPrimaryId, nextPrimaryId: homeId)
        guard !order.isEmpty else { return }
        do {
            try await APIClient.shared.restPatch(
                "home_locations?id=eq.\(order[0].uuidString)&family_id=eq.\(familyId)",
                body: ["is_primary": false]
            )
            do {
                try await APIClient.shared.restPatch(
                    "home_locations?id=eq.\(order[1].uuidString)&family_id=eq.\(familyId)",
                    body: ["is_primary": true]
                )
            } catch {
                try? await APIClient.shared.restPatch(
                    "home_locations?id=eq.\(order[0].uuidString)&family_id=eq.\(familyId)",
                    body: ["is_primary": true]
                )
                throw error
            }
            await refreshFamily()
            errorMessage = nil
        } catch {
            let message = error.localizedDescription
            await refreshFamily()
            errorMessage = message
        }
    }

    func addHome(label: String, address: String, coordinate: Coordinate) async {
        if demoMode {
            demo.addHome(label: label, address: address, coordinate: coordinate)
            family = demo.family
            return
        }
        guard let familyId = family?.id.uuidString else { return }
        do {
            try await APIClient.shared.restUpsert(
                "home_locations",
                body: [
                    "family_id": familyId,
                    "label": label,
                    "address": address,
                    "lat": coordinate.lat,
                    "lng": coordinate.lng,
                    "radius_m": 150,
                    "is_primary": false
                ]
            )
            await refreshFamily()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveSleepover(teenId: UUID, label: String, address: String, coordinate: Coordinate) async {
        if demoMode {
            demo.setSleepover(teenId: teenId, label: label, address: address, coordinate: coordinate)
            family = demo.family
            await refreshLiveActivity()
            return
        }
        guard let family else { return }
        let nightDate = CurfewEngine.nightDate(now: Date(), timeZone: TimeZone(identifier: family.timezone) ?? .current)
        let expires = Calendar.current.date(byAdding: .hour, value: 8, to: Date()) ?? Date()
        do {
            if let nightId = liveStates[teenId]?.nightId {
                try await APIClient.shared.restPatch(
                    "nights?id=eq.\(nightId.uuidString)",
                    body: [
                        "override_destination_label": label,
                        "override_destination_address": address,
                        "override_lat": coordinate.lat,
                        "override_lng": coordinate.lng,
                        "override_radius_m": 150,
                        "override_expires_at": ISO8601DateFormatter().string(from: expires)
                    ]
                )
            } else {
                try await APIClient.shared.restUpsert(
                    "nights",
                    body: [
                        "teen_id": teenId.uuidString,
                        "family_id": family.id.uuidString,
                        "night_date": nightDate,
                        "effective_curfew_at": ISO8601DateFormatter().string(from: Date()),
                        "override_destination_label": label,
                        "override_destination_address": address,
                        "override_lat": coordinate.lat,
                        "override_lng": coordinate.lng,
                        "override_radius_m": 150,
                        "override_expires_at": ISO8601DateFormatter().string(from: expires)
                    ]
                )
            }
            await refreshFamily()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveCaregiverRoute(teenId: UUID, homeLocationId: UUID?, parent1: UUID?, parent2: UUID?) async {
        if demoMode {
            demo.updateRoute(teenId: teenId, homeLocationId: homeLocationId, parent1: parent1, parent2: parent2)
            family = demo.family
            return
        }
        do {
            var body: [String: Any] = [
                "teen_id": teenId.uuidString,
                "parent1_caregiver_id": parent1?.uuidString as Any? ?? NSNull(),
                "parent2_caregiver_id": parent2?.uuidString as Any? ?? NSNull()
            ]
            if let homeLocationId {
                body["home_location_id"] = homeLocationId.uuidString
            } else {
                body["home_location_id"] = NSNull()
            }
            try await APIClient.shared.restUpsert("teen_caregiver_routes", body: body)
            await refreshFamily()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func extendTonightCurfew(teenId: UUID, minutes: Int = 15) async {
        let zone = TimeZone(identifier: activeFamily?.timezone ?? "America/Los_Angeles") ?? .current
        let current = teenState(for: teenId)?.night.effectiveCurfew ?? Date()
        let next = current.addingTimeInterval(TimeInterval(minutes * 60))
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        formatter.timeZone = zone
        await saveTonightOverride(teenId: teenId, clock: formatter.string(from: next))
        await refreshLiveActivity()
    }

    func maybeAutoStartLiveActivity() async {
        liveActivity.refreshState()
        guard !liveActivity.isActive, !liveActivityUserStopped else { return }
        guard liveActivity.canStart else { return }
        guard curfewWindowIsActive else { return }
        await startLiveActivity()
    }

    func stopLiveActivityFromSettings() async {
        liveActivityUserStopped = true
        await endLiveActivity()
        liveActivityFeedback = LiveActivityFeedback.stopped
    }

    func startLiveActivityFromSettings() async {
        liveActivityUserStopped = false
        liveActivity.refreshState()
        if let reason = LiveActivityFeedback.startBlockReason(
            teenCount: parentTeens.count,
            activitiesEnabled: liveActivity.canStart
        ) {
            liveActivityFeedback = reason
            liveActivity.lastError = reason
            return
        }
        await startLiveActivity()
        if liveActivity.isActive {
            liveActivityFeedback = LiveActivityFeedback.started
        } else {
            liveActivityFeedback = liveActivity.lastError ?? "Live Activity could not start."
        }
    }

    private var curfewWindowIsActive: Bool {
        let now = demoMode ? demo.now : Date()
        return parentTeens.contains { teen in
            let status = teenState(for: teen.id)?.night.status ?? .pending
            if isTeenHome(teen.id) || status.isArrivedHome { return false }
            guard let curfew = teenState(for: teen.id)?.night.effectiveCurfew else { return true }
            return now >= curfew.addingTimeInterval(-4 * 3600)
        }
    }

    func startLiveActivity() async {
        guard let teen = parentTeens.first(where: { $0.id == activeSelectedTeenId }) ?? parentTeens.first else { return }
        let state = teenState(for: teen.id)
        let destination = destination(for: teen.id)
        let now = demoMode ? demo.now : Date()
        liveActivity.start(
            familyName: activeFamily?.name ?? "Porchlight",
            teenName: teen.displayName,
            curfewClock: state.map { DemoStore.timeString($0.night.effectiveCurfew, timeZoneIdentifier: familyTimeZoneIdentifier) } ?? "—",
            countdown: state.map { CurfewEngine.countdownText(until: $0.night.effectiveCurfew, now: now) } ?? "—",
            homeLabel: destination?.label ?? "Home",
            status: liveActivityStatus(for: teen.id)
        )
    }

    func refreshLiveActivity() async {
        liveActivity.refreshState()
        guard liveActivity.isActive,
              let teen = parentTeens.first(where: { $0.id == activeSelectedTeenId }) ?? parentTeens.first else { return }
        let state = teenState(for: teen.id)
        let destination = destination(for: teen.id)
        let now = demoMode ? demo.now : Date()
        await liveActivity.update(
            teenName: teen.displayName,
            curfewClock: state.map { DemoStore.timeString($0.night.effectiveCurfew, timeZoneIdentifier: familyTimeZoneIdentifier) } ?? "—",
            countdown: state.map { CurfewEngine.countdownText(until: $0.night.effectiveCurfew, now: now) } ?? "—",
            homeLabel: destination?.label ?? "Home",
            status: liveActivityStatus(for: teen.id)
        )
    }

    func endLiveActivity() async {
        await liveActivity.end()
    }

    private func liveActivityStatus(for teenId: UUID) -> String {
        let status = teenState(for: teenId)?.night.status ?? .pending
        if status == .leftAfterArrival { return "Left home!" }
        if isTeenHome(teenId) || status.isArrivedHome { return "Home safe" }
        if status == .nudgeSent || status == .graceHold { return "Head home" }
        return "Out tonight"
    }

    private func loadHomes(familyId: String) async throws -> [HomeLocation] {
        let rows = try await APIClient.shared.restGet("home_locations?family_id=eq.\(familyId)&select=*") as? [[String: Any]] ?? []
        return rows.compactMap { row in
            guard let id = row["id"] as? String, let uuid = UUID(uuidString: id) else { return nil }
            return HomeLocation(
                id: uuid,
                label: row["label"] as? String ?? "Home",
                address: row["address"] as? String ?? "",
                coordinate: Coordinate(lat: Self.doubleValue(row["lat"]), lng: Self.doubleValue(row["lng"])),
                radiusM: Self.doubleValue(row["radius_m"], fallback: 150),
                isPrimary: row["is_primary"] as? Bool ?? false
            )
        }
    }

    private func loadCaregivers(familyId: String) async throws -> [Caregiver] {
        let rows = try await APIClient.shared.restGet("caregivers?family_id=eq.\(familyId)&select=*") as? [[String: Any]] ?? []
        return rows.compactMap { row in
            guard let id = row["id"] as? String, let uuid = UUID(uuidString: id) else { return nil }
            return Caregiver(
                id: uuid,
                userId: (row["user_id"] as? String).flatMap(UUID.init(uuidString:)),
                displayName: row["display_name"] as? String ?? "Caregiver",
                role: row["role"] as? String ?? "Caregiver",
                phoneE164: row["phone_e164"] as? String,
                alertEnabled: row["alert_enabled"] as? Bool ?? true
            )
        }
    }

    private func loadWakeUpPhone(userId: String, caregivers: [Caregiver]) async throws -> String {
        let rows = try await APIClient.shared.restGet("profiles?id=eq.\(userId)&select=phone_e164") as? [[String: Any]] ?? []
        let profilePhone = rows.first?["phone_e164"] as? String
        let caregiverPhone = caregivers.first { $0.userId?.uuidString == userId }?.phoneE164
        return WakeUpPhoneHydration.resolvedPhone(profilePhone: profilePhone, caregiverPhone: caregiverPhone)
    }

    private func loadRoutes(teenIds: [UUID]) async throws -> [TeenCaregiverRoute] {
        guard !teenIds.isEmpty else { return [] }
        let list = teenIds.map(\.uuidString).joined(separator: ",")
        let rows = try await APIClient.shared.restGet("teen_caregiver_routes?teen_id=in.(\(list))&select=*") as? [[String: Any]] ?? []
        return rows.compactMap { row in
            guard let id = row["id"] as? String, let uuid = UUID(uuidString: id),
                  let teen = row["teen_id"] as? String, let teenId = UUID(uuidString: teen) else { return nil }
            return TeenCaregiverRoute(
                id: uuid,
                teenId: teenId,
                homeLocationId: (row["home_location_id"] as? String).flatMap(UUID.init(uuidString:)),
                parent1CaregiverId: (row["parent1_caregiver_id"] as? String).flatMap(UUID.init(uuidString:)),
                parent2CaregiverId: (row["parent2_caregiver_id"] as? String).flatMap(UUID.init(uuidString:))
            )
        }
    }

    private func loadTeens(familyId: String) async throws -> [TeenProfile] {
        let rows = try await APIClient.shared.restGet("teens?family_id=eq.\(familyId)&select=*") as? [[String: Any]] ?? []
        let ids = rows.compactMap { $0["user_id"] as? String }
        var names: [String: String] = [:]
        if !ids.isEmpty {
            let profiles = try await APIClient.shared.restGet("profiles?id=in.(\(ids.joined(separator: ",")))&select=id,display_name") as? [[String: Any]] ?? []
            for profile in profiles {
                if let id = profile["id"] as? String {
                    names[id] = profile["display_name"] as? String ?? "Teen"
                }
            }
        }
        return rows.compactMap { row in
            guard let id = row["user_id"] as? String, let uuid = UUID(uuidString: id) else { return nil }
            return TeenProfile(
                id: uuid,
                displayName: names[id] ?? "Teen",
                weeknightCurfew: Self.clockValue(row["weeknight_curfew"], fallback: "22:00"),
                weekendCurfew: Self.clockValue(row["weekend_curfew"], fallback: "23:30"),
                onTimeStreak: row["on_time_streak"] as? Int ?? 0,
                defaultHomeLocationId: (row["default_home_location_id"] as? String).flatMap(UUID.init(uuidString:)),
                trackingMode: TrackingMode(rawValue: row["tracking_mode"] as? String ?? "always_on") ?? .alwaysOn,
                privacyWindowMinutes: row["privacy_window_minutes"] as? Int ?? 30,
                alertOnLeaveAfterArrival: row["alert_on_leave_after_arrival"] as? Bool ?? true
            )
        }
    }

    private func loadLiveNightStates(familyId: String, teens: [TeenProfile], timezone: String) async throws {
        let zone = TimeZone(identifier: timezone) ?? .current
        let nightDate = CurfewEngine.nightDate(now: Date(), timeZone: zone)
        let nights = try await APIClient.shared.restGet("nights?family_id=eq.\(familyId)&night_date=eq.\(nightDate)&select=*") as? [[String: Any]] ?? []
        let overrides = try await APIClient.shared.restGet("curfew_overrides?night_date=eq.\(nightDate)&select=*") as? [[String: Any]] ?? []
        var next: [UUID: TeenNightState] = [:]
        for teen in teens {
            let nightRow = nights.first { ($0["teen_id"] as? String).flatMap(UUID.init(uuidString:)) == teen.id }
            let override = overrides.first { ($0["teen_id"] as? String).flatMap(UUID.init(uuidString:)) == teen.id }
            let heartbeats = try await APIClient.shared.restGet("heartbeats?teen_id=eq.\(teen.id.uuidString)&select=*&order=recorded_at.desc&limit=1") as? [[String: Any]] ?? []
            let extensions = try await APIClient.shared.restGet("extension_requests?teen_id=eq.\(teen.id.uuidString)&status=eq.pending&select=*") as? [[String: Any]] ?? []
            next[teen.id] = TeenNightState(
                teenId: teen.id,
                nightId: (nightRow?["id"] as? String).flatMap(UUID.init(uuidString:)),
                heartbeat: Self.heartbeat(from: heartbeats.first),
                night: Self.night(from: nightRow, teen: teen, nightDate: nightDate, overrideClock: Self.clockValue(override?["curfew_time"], fallback: ""), timezone: timezone),
                overrideClock: override == nil ? nil : Self.clockValue(override?["curfew_time"], fallback: ""),
                pendingExtension: Self.extensionRequest(from: extensions.first, teen: teen)
            )
        }
        liveStates = next
    }

    private static func heartbeat(from row: [String: Any]?) -> HeartbeatSample {
        guard let row else {
            return HeartbeatSample(recordedAt: Date(), coordinate: nil, previous: nil, heading: nil, speedMps: nil, batteryPercent: nil, locationEnabled: true)
        }
        let lat = optionalDouble(row["lat"])
        let lng = optionalDouble(row["lng"])
        let previousLat = optionalDouble(row["previous_lat"])
        let previousLng = optionalDouble(row["previous_lng"])
        return HeartbeatSample(
            recordedAt: isoDate(row["recorded_at"] as? String) ?? Date(),
            coordinate: lat != nil && lng != nil ? Coordinate(lat: lat!, lng: lng!) : nil,
            previous: previousLat != nil && previousLng != nil ? Coordinate(lat: previousLat!, lng: previousLng!) : nil,
            heading: optionalDouble(row["heading"]),
            speedMps: optionalDouble(row["speed_mps"]),
            batteryPercent: row["battery_percent"] as? Int ?? (row["battery_percent"] as? NSNumber)?.intValue,
            locationEnabled: row["location_enabled"] as? Bool ?? true
        )
    }

    private static func night(from row: [String: Any]?, teen: TeenProfile, nightDate: String, overrideClock: String, timezone: String) -> NightRecord {
        let zone = TimeZone(identifier: timezone) ?? .current
        let clock = overrideClock.isEmpty
            ? CurfewEngine.effectiveClock(teen: teen, nightDate: nightDate, timeZone: zone, overrideClock: nil)
            : overrideClock
        let fallbackCurfew = CurfewEngine.curfewDate(nightDate: nightDate, clock: clock, timeZone: zone, extraMinutes: row?["extension_minutes"] as? Int ?? 0)
        return NightRecord(
            nightDate: nightDate,
            teenId: teen.id,
            status: NightStatus(rawValue: row?["status"] as? String ?? "pending") ?? .pending,
            arrivedAt: isoDate(row?["arrived_at"] as? String),
            quietArrival: row?["quiet_arrival"] as? Bool ?? false,
            effectiveCurfew: isoDate(row?["effective_curfew_at"] as? String) ?? fallbackCurfew,
            nudgeSentAt: isoDate(row?["nudge_sent_at"] as? String),
            offlineWarningSentAt: isoDate(row?["offline_warning_sent_at"] as? String),
            graceStartedAt: isoDate(row?["grace_started_at"] as? String),
            extensionMinutes: row?["extension_minutes"] as? Int ?? 0,
            escalationStartedAt: nil,
            pushSentAt: nil,
            parent1CallAt: nil,
            parent2CallAt: nil,
            acknowledgedAt: nil,
            leftAfterArrivalAt: isoDate(row?["left_after_arrival_at"] as? String),
            overrideDestinationLabel: row?["override_destination_label"] as? String,
            overrideDestinationAddress: row?["override_destination_address"] as? String,
            overrideCoordinate: {
                let lat = optionalDouble(row?["override_lat"])
                let lng = optionalDouble(row?["override_lng"])
                guard let lat, let lng else { return nil }
                return Coordinate(lat: lat, lng: lng)
            }(),
            overrideRadiusM: optionalDouble(row?["override_radius_m"]),
            overrideExpiresAt: isoDate(row?["override_expires_at"] as? String)
        )
    }

    private static func extensionRequest(from row: [String: Any]?, teen: TeenProfile) -> ExtensionRequest? {
        guard let row, let id = row["id"] as? String, let uuid = UUID(uuidString: id) else { return nil }
        return ExtensionRequest(
            id: uuid,
            teenId: teen.id,
            teenName: teen.displayName,
            requestedMinutes: row["requested_minutes"] as? Int ?? 15,
            status: row["status"] as? String ?? "pending",
            createdAt: isoDate(row["created_at"] as? String) ?? Date()
        )
    }

    private static func clockValue(_ value: Any?, fallback: String) -> String {
        guard let raw = value as? String, !raw.isEmpty else { return fallback }
        return String(raw.prefix(5))
    }

    private static func doubleValue(_ value: Any?, fallback: Double = 0) -> Double {
        optionalDouble(value) ?? fallback
    }

    private static func optionalDouble(_ value: Any?) -> Double? {
        if let number = value as? Double { return number }
        if let number = value as? Int { return Double(number) }
        if let number = value as? NSNumber { return number.doubleValue }
        return nil
    }

    private static func isoDate(_ value: String?) -> Date? {
        guard let value else { return nil }
        return ISO8601DateFormatter().date(from: value) ?? ISO8601DateFormatter.fractional.date(from: value)
    }
}

private extension ISO8601DateFormatter {
    static let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
}

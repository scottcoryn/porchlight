import Combine
import Foundation

@MainActor
final class DemoStore: ObservableObject {
    @Published var family: FamilySnapshot
    @Published var currentUserId: UUID
    @Published var role: FamilyRole
    @Published var selectedTeenId: UUID
    @Published var previewTeenId: UUID
    @Published var teenStates: [UUID: TeenNightState]
    @Published var events: [String] = []
    @Published var now: Date
    @Published var morningReportPushEnabled: Bool
    @Published var morningReportTime: String

    let parent1Id = UUID()
    let parent2Id = UUID()
    let johnnyId = UUID()
    let jayceId = UUID()
    let solangeId = UUID()
    let primaryHomeId = UUID()
    let momsHouseId = UUID()
    let scottId = UUID()
    let stephanieId = UUID()
    let karaId = UUID()

    init() {
        let familySnapshot = FamilySnapshot(
            id: UUID(),
            name: "The Hale Family",
            homeAddress: "18 Porchlight Lane",
            home: Coordinate(lat: 37.7749, lng: -122.4194),
            geofenceRadiusM: 150,
            graceMinutes: 8,
            timezone: "America/Los_Angeles",
            inviteCode: "H4L3PQ",
            twilioAlertNumber: AppConfig.twilioAlertNumber.isEmpty ? "+15555550100" : AppConfig.twilioAlertNumber,
            members: [],
            teens: []
        )
        let evening = DemoStore.sampleEvening()
        let morningEnabled = UserDefaults.standard.object(forKey: "porchlight.morningReportPushEnabled") as? Bool ?? true
        let morningTime = MorningReportClock.normalized(UserDefaults.standard.string(forKey: "porchlight.morningReportTime") ?? MorningReportClock.defaultTime)

        family = familySnapshot
        currentUserId = UUID()
        role = .parent
        selectedTeenId = UUID()
        previewTeenId = UUID()
        teenStates = [:]
        now = evening
        morningReportPushEnabled = morningEnabled
        morningReportTime = morningTime

        currentUserId = parent1Id
        selectedTeenId = johnnyId
        previewTeenId = johnnyId
        bootstrap()
        applyRole(.parent)
    }

    var teens: [TeenProfile] { family.teens }

    var selectedTeen: TeenProfile {
        teenProfile(for: selectedTeenId) ?? teens.first ?? TeenProfile(id: johnnyId, displayName: "Johnny", weeknightCurfew: "22:30", weekendCurfew: "00:00", onTimeStreak: 12)
    }

    var previewTeen: TeenProfile {
        teenProfile(for: previewTeenId) ?? selectedTeen
    }

    var currentTeen: TeenProfile {
        role == .teen ? previewTeen : selectedTeen
    }

    func teenProfile(for id: UUID) -> TeenProfile? {
        family.teens.first { $0.id == id }
    }

    func state(for teenId: UUID) -> TeenNightState {
        teenStates[teenId] ?? makeState(teenId: teenId, battery: 64, lat: 37.8199)
    }

    func destination(for teenId: UUID) -> ResolvedDestination {
        let teen = teenProfile(for: teenId) ?? selectedTeen
        return DestinationResolver.resolve(
            now: now,
            teen: teen,
            family: family,
            night: teenStates[teenId]?.night
        )
    }

    func isHome(_ teenId: UUID) -> Bool {
        let dest = destination(for: teenId)
        return CurfewEngine.isHome(sample: state(for: teenId).heartbeat, home: dest.coordinate, radius: dest.radiusM)
    }

    func distanceMeters(for teenId: UUID) -> Double? {
        guard let coordinate = state(for: teenId).heartbeat.coordinate else { return nil }
        return CurfewEngine.distanceMeters(from: coordinate, to: destination(for: teenId).coordinate)
    }

    func applyRole(_ role: FamilyRole) {
        self.role = role
        currentUserId = role == .parent ? parent1Id : previewTeenId
    }

    func selectTeen(_ teenId: UUID) {
        selectedTeenId = teenId
    }

    func selectPreviewTeen(_ teenId: UUID) {
        previewTeenId = teenId
        if role == .teen {
            currentUserId = teenId
        }
    }

    func resetEvening() {
        now = DemoStore.sampleEvening()
        for teen in family.teens {
            teenStates[teen.id] = makeState(
                teenId: teen.id,
                battery: demoBattery(for: teen.id),
                lat: demoLatitude(for: teen.id)
            )
        }
        events = ["Evening reset. Johnny, Jayce, and Solange are out with their own curfews."]
        evaluate()
    }

    func run(_ scenario: DemoScenario, teenId: UUID? = nil) {
        let targetId = teenId ?? selectedTeenId
        switch scenario {
        case .idle:
            resetEvening()
        case .allHomeOnTime:
            resetEvening()
            now = DemoStore.sampleEvening().addingTimeInterval(8 * 60)
            for teen in family.teens {
                arriveHome(teenId: teen.id)
            }
            events.insert("All Home On Time. Every teen arrived before their own curfew.", at: 0)
        case .onTimeArrival:
            resetEvening()
            now = DemoStore.sampleEvening().addingTimeInterval(8 * 60)
            arriveHome(teenId: targetId)
        case .graceBuffer:
            resetEvening()
            guard let teen = teenProfile(for: targetId) else { return }
            now = effectiveCurfewDate(for: teen, state: state(for: targetId))
            updateState(targetId) { state in
                state.heartbeat = HeartbeatSample(
                    recordedAt: now,
                    coordinate: Coordinate(lat: 37.7850, lng: -122.4194),
                    previous: Coordinate(lat: 37.7900, lng: -122.4194),
                    heading: 180,
                    speedMps: 1.6,
                    batteryPercent: 41,
                    locationEnabled: true
                )
            }
            evaluate()
            events.insert("Curfew hit. \(teen.displayName) is 0.7 miles away and heading home — grace hold started.", at: 0)
        case .missedCurfew:
            resetEvening()
            guard let teen = teenProfile(for: targetId) else { return }
            let curfew = effectiveCurfewDate(for: teen, state: state(for: targetId))
            now = curfew
            evaluate()
            now = curfew.addingTimeInterval(2 * 60)
            evaluate()
            now = curfew.addingTimeInterval(4 * 60)
            updateState(targetId) { state in
                state.night.parent1CallAt = curfew.addingTimeInterval(2 * 60)
            }
            evaluate()
        case .lowBattery:
            resetEvening()
            now = DemoStore.sampleEvening().addingTimeInterval(-30 * 60)
            updateState(targetId) { state in
                state.heartbeat.batteryPercent = 8
                state.heartbeat.recordedAt = now
            }
            evaluate()
        case .momsHouse:
            resetEvening()
            setDefaultHome(teenId: jayceId, homeId: momsHouseId)
            selectedTeenId = jayceId
            events.insert("Jayce's default home is Mom's House tonight.", at: 0)
        case .sleepoverPin:
            resetEvening()
            setSleepover(
                teenId: targetId,
                label: "Sleepover: Jake's",
                address: "9 Oak Court",
                coordinate: Coordinate(lat: 37.7899, lng: -122.4094)
            )
        case .leftAfterArriving:
            simulateLeftAfterArriving(teenId: targetId)
        }
    }

    func arriveHome(teenId: UUID) {
        let dest = destination(for: teenId)
        updateState(teenId) { state in
            state.heartbeat = HeartbeatSample(
                recordedAt: now,
                coordinate: Coordinate(lat: dest.coordinate.lat + 0.00005, lng: dest.coordinate.lng - 0.00005),
                previous: state.heartbeat.coordinate,
                heading: 180,
                speedMps: 0.3,
                batteryPercent: state.heartbeat.batteryPercent,
                locationEnabled: true
            )
        }
        evaluate()
    }

    func updateHeartbeat(_ sample: HeartbeatSample, teenId: UUID) {
        updateState(teenId) { state in
            state.heartbeat = sample
        }
        evaluate()
    }

    func requestExtension(teenId: UUID? = nil) {
        let id = teenId ?? previewTeenId
        guard let teen = teenProfile(for: id) else { return }
        updateState(id) { state in
            state.pendingExtension = ExtensionRequest(
                id: UUID(),
                teenId: id,
                teenName: teen.displayName,
                requestedMinutes: 15,
                status: "pending",
                createdAt: now
            )
        }
        events.insert("\(teen.displayName) requested a 15-minute extension.", at: 0)
    }

    func respondToExtension(teenId: UUID, approve: Bool) {
        guard var state = teenStates[teenId], var request = state.pendingExtension else { return }
        request.status = approve ? "approved" : "declined"
        state.pendingExtension = nil
        if approve {
            state.night.extensionMinutes += 15
            state.night.effectiveCurfew = state.night.effectiveCurfew.addingTimeInterval(15 * 60)
            events.insert("Parent approved +15 minutes for \(request.teenName).", at: 0)
        } else {
            events.insert("Parent declined \(request.teenName)'s extension.", at: 0)
        }
        teenStates[teenId] = state
    }

    func setTonightOverride(_ clock: String?, teenId: UUID) {
        guard let teen = teenProfile(for: teenId) else { return }
        updateState(teenId) { state in
            state.overrideClock = clock
            state.night.effectiveCurfew = effectiveCurfewDate(for: teen, state: state)
        }
        let name = teen.displayName
        events.insert(clock == nil ? "\(name)'s tonight override cleared." : "\(name) tonight only: curfew is \(clock!).", at: 0)
        evaluate()
    }

    func updateMorningReportPrefs(enabled: Bool, time: String) {
        morningReportPushEnabled = enabled
        morningReportTime = MorningReportClock.normalized(time)
        UserDefaults.standard.set(morningReportPushEnabled, forKey: "porchlight.morningReportPushEnabled")
        UserDefaults.standard.set(morningReportTime, forKey: "porchlight.morningReportTime")
    }

    func acknowledge(teenId: UUID) {
        updateState(teenId) { state in
            state.night.acknowledgedAt = now
            state.night.status = .acknowledged
        }
        events.insert("Parent tapped I'm Awake for \(teenProfile(for: teenId)?.displayName ?? "teen"). Escalation stopped.", at: 0)
    }

    func updateCurfews(teenId: UUID, weeknight: String, weekend: String) {
        guard let index = family.teens.firstIndex(where: { $0.id == teenId }) else { return }
        family.teens[index].weeknightCurfew = weeknight
        family.teens[index].weekendCurfew = weekend
        if let teen = teenProfile(for: teenId), var state = teenStates[teenId] {
            state.night.effectiveCurfew = effectiveCurfewDate(for: teen, state: state)
            teenStates[teenId] = state
        }
    }

    func addTeen(name: String, weeknight: String, weekend: String) {
        let id = UUID()
        let teen = TeenProfile(
            id: id,
            displayName: name,
            weeknightCurfew: weeknight,
            weekendCurfew: weekend,
            onTimeStreak: 0
        )
        family.teens.append(teen)
        family.members.append(FamilyMember(id: id, displayName: name, role: .teen, parentSlot: nil, phoneE164: nil))
        family.caregiverRoutes.append(
            TeenCaregiverRoute(
                id: UUID(),
                teenId: id,
                homeLocationId: nil,
                parent1CaregiverId: scottId,
                parent2CaregiverId: stephanieId
            )
        )
        teenStates[id] = makeState(teenId: id, battery: 72, lat: 37.8088)
        selectedTeenId = id
        events.insert("\(name) added with a \(weeknight) weeknight curfew.", at: 0)
        evaluate()
    }

    func setDefaultHome(teenId: UUID, homeId: UUID?) {
        guard let index = family.teens.firstIndex(where: { $0.id == teenId }) else { return }
        family.teens[index].defaultHomeLocationId = homeId
        let label = family.homeLocations.first { $0.id == homeId }?.label ?? "Primary Home"
        events.insert("\(family.teens[index].displayName)'s default home is \(label).", at: 0)
        evaluate()
    }

    func setPrimaryHome(homeId: UUID) {
        guard family.homeLocations.contains(where: { $0.id == homeId }) else { return }
        for index in family.homeLocations.indices {
            family.homeLocations[index].isPrimary = family.homeLocations[index].id == homeId
        }
        if let primary = family.homeLocations.first(where: { $0.id == homeId }) {
            family.homeAddress = primary.address
            family.home = primary.coordinate
            family.geofenceRadiusM = primary.radiusM
        }
        events.insert("Default home is \(family.homeLocations.first { $0.id == homeId }?.label ?? "Home").", at: 0)
        evaluate()
    }

    func addHome(label: String, address: String, coordinate: Coordinate, radiusM: Double = 150) {
        let home = HomeLocation(
            id: UUID(),
            label: label,
            address: address,
            coordinate: coordinate,
            radiusM: radiusM,
            isPrimary: false
        )
        family.homeLocations.append(home)
        events.insert("Added \(label) at \(address).", at: 0)
    }

    func setSleepover(teenId: UUID, label: String, address: String, coordinate: Coordinate) {
        guard let teen = teenProfile(for: teenId) else { return }
        let expires = Calendar.current.date(byAdding: .hour, value: 8, to: now)
        updateState(teenId) { state in
            state.night.overrideDestinationLabel = label
            state.night.overrideDestinationAddress = address
            state.night.overrideCoordinate = coordinate
            state.night.overrideRadiusM = 150
            state.night.overrideExpiresAt = expires
        }
        events.insert("\(teen.displayName) has a one-night pin at \(label). It expires tomorrow morning.", at: 0)
        evaluate()
    }

    func clearSleepover(teenId: UUID) {
        updateState(teenId) { state in
            state.night.overrideDestinationLabel = nil
            state.night.overrideDestinationAddress = nil
            state.night.overrideCoordinate = nil
            state.night.overrideRadiusM = nil
            state.night.overrideExpiresAt = nil
        }
        events.insert("Tonight's sleepover pin cleared.", at: 0)
        evaluate()
    }

    func updateTeenSafety(
        teenId: UUID,
        trackingMode: TrackingMode? = nil,
        privacyWindowMinutes: Int? = nil,
        alertOnLeaveAfterArrival: Bool? = nil
    ) {
        guard let index = family.teens.firstIndex(where: { $0.id == teenId }) else { return }
        if let trackingMode { family.teens[index].trackingMode = trackingMode }
        if let privacyWindowMinutes { family.teens[index].privacyWindowMinutes = privacyWindowMinutes }
        if let alertOnLeaveAfterArrival { family.teens[index].alertOnLeaveAfterArrival = alertOnLeaveAfterArrival }
    }

    func updateRoute(teenId: UUID, homeLocationId: UUID?, parent1: UUID?, parent2: UUID?) {
        if let index = family.caregiverRoutes.firstIndex(where: { $0.teenId == teenId && $0.homeLocationId == homeLocationId }) {
            family.caregiverRoutes[index].parent1CaregiverId = parent1
            family.caregiverRoutes[index].parent2CaregiverId = parent2
        } else {
            family.caregiverRoutes.append(
                TeenCaregiverRoute(
                    id: UUID(),
                    teenId: teenId,
                    homeLocationId: homeLocationId,
                    parent1CaregiverId: parent1,
                    parent2CaregiverId: parent2
                )
            )
        }
        let destLabel = family.homeLocations.first { $0.id == homeLocationId }?.label ?? "Primary Home"
        events.insert("Updated caregiver routing for \(teenProfile(for: teenId)?.displayName ?? "teen") at \(destLabel).", at: 0)
    }

    func simulateLeftAfterArriving(teenId: UUID) {
        resetEvening()
        now = DemoStore.sampleEvening().addingTimeInterval(5 * 60)
        arriveHome(teenId: teenId)
        now = DemoStore.sampleEvening().addingTimeInterval(35 * 60)
        updateState(teenId) { state in
            state.heartbeat = HeartbeatSample(
                recordedAt: now,
                coordinate: Coordinate(lat: 37.8199, lng: -122.4194),
                previous: state.heartbeat.coordinate,
                heading: 0,
                speedMps: 1.4,
                batteryPercent: state.heartbeat.batteryPercent,
                locationEnabled: true
            )
        }
        evaluate()
    }

    func evaluate() {
        for teen in family.teens {
            evaluate(teenId: teen.id)
        }
    }

    func sleepReport() -> [SleepReportRow] {
        family.teens.map { teen in
            let state = state(for: teen.id)
            return SleepReportRow(
                id: teen.id,
                teenName: teen.displayName,
                arrivedAt: state.night.arrivedAt,
                status: state.night.status,
                streak: teen.onTimeStreak
            )
        }
    }

    private func evaluate(teenId: UUID) {
        guard let teen = teenProfile(for: teenId), var state = teenStates[teenId] else { return }
        if state.night.acknowledgedAt != nil { return }

        let dest = destination(for: teenId)
        let home = CurfewEngine.isHome(sample: state.heartbeat, home: dest.coordinate, radius: dest.radiusM)
        if let arrivedAt = state.night.arrivedAt {
            if home {
                if state.night.status == .leftAfterArrival {
                    state.night.status = arrivedAt <= state.night.effectiveCurfew ? .arrivedOnTime : .arrivedLate
                    state.night.quietArrival = arrivedAt <= state.night.effectiveCurfew
                    events.insert("\(teen.displayName) is back at \(dest.label).", at: 0)
                }
                teenStates[teenId] = state
                return
            }
            if teen.alertOnLeaveAfterArrival {
                if state.night.leftAfterArrivalAt == nil {
                    state.night.leftAfterArrivalAt = now
                    state.night.status = .leftAfterArrival
                    state.night.quietArrival = false
                    state.night.escalationStartedAt = now
                    state.night.pushSentAt = now
                    let route = DestinationResolver.route(teenId: teenId, destination: dest, family: family)
                    events.insert("URGENT: \(teen.displayName) left \(dest.label) after arriving. Time-sensitive push sent to \(route.parent1?.displayName ?? "Parent 1").", at: 0)
                } else if state.night.parent1CallAt == nil, let pushed = state.night.pushSentAt, now.timeIntervalSince(pushed) >= 120 {
                    state.night.parent1CallAt = now
                    let route = DestinationResolver.route(teenId: teenId, destination: dest, family: family)
                    events.insert("T+2: Twilio wake-up call placed to \(route.parent1?.displayName ?? "Parent 1") because \(teen.displayName) left home.", at: 0)
                } else if state.night.parent1CallAt != nil, state.night.parent2CallAt == nil,
                          now.timeIntervalSince(state.night.parent1CallAt!) >= 120 {
                    state.night.parent2CallAt = now
                    let route = DestinationResolver.route(teenId: teenId, destination: dest, family: family)
                    events.insert("Parent 1 did not acknowledge. Twilio call placed to \(route.parent2?.displayName ?? "Parent 2") for \(teen.displayName).", at: 0)
                }
                teenStates[teenId] = state
                return
            }
            teenStates[teenId] = state
            return
        }

        if home {
            state.night.arrivedAt = now
            if now <= state.night.effectiveCurfew || state.night.graceStartedAt != nil {
                state.night.quietArrival = true
                state.night.status = now <= state.night.effectiveCurfew ? .arrivedOnTime : .arrivedDuringGrace
                bumpStreak(teenId: teenId)
                events.insert("\(teen.displayName) arrived quietly at \(dest.label) at \(Self.timeString(now, timeZoneIdentifier: family.timezone)).", at: 0)
            } else {
                state.night.quietArrival = false
                state.night.status = .arrivedLate
                events.insert("\(teen.displayName) arrived at \(dest.label) after curfew. Logged for the morning report.", at: 0)
            }
            teenStates[teenId] = state
            return
        }

        if now < state.night.effectiveCurfew {
            let batteryLow = (state.heartbeat.batteryPercent ?? 100) < CurfewEngine.lowBatteryPercent
            let stale = now.timeIntervalSince(state.heartbeat.recordedAt) >= CurfewEngine.staleHeartbeatMinutes * 60
            if state.night.offlineWarningSentAt == nil && (batteryLow || stale || !state.heartbeat.locationEnabled) {
                state.night.offlineWarningSentAt = now
                events.insert("Parent warning: \(teen.displayName) is away and the phone may go quiet before curfew.", at: 0)
            }
            if state.night.effectiveCurfew.timeIntervalSince(now) <= CurfewEngine.nudgeLeadMinutes * 60,
               state.night.nudgeSentAt == nil {
                state.night.nudgeSentAt = now
                state.night.status = .nudgeSent
                events.insert("\(teen.displayName) nudge: 15 min until curfew — head home or request +15.", at: 0)
            }
            teenStates[teenId] = state
            return
        }

        let distance = state.heartbeat.coordinate.map { CurfewEngine.distanceMeters(from: $0, to: dest.coordinate) }
        let withinMile = (distance ?? .greatestFiniteMagnitude) <= CurfewEngine.oneMileMeters
        let movingHome = CurfewEngine.headingHome(sample: state.heartbeat, home: dest.coordinate)
        if state.night.graceStartedAt == nil && withinMile && movingHome {
            state.night.graceStartedAt = now
            state.night.status = .graceHold
            events.insert("Grace buffer holding wake-up for \(teen.displayName) for \(family.graceMinutes) minutes.", at: 0)
            teenStates[teenId] = state
            return
        }
        if let started = state.night.graceStartedAt,
           now < started.addingTimeInterval(TimeInterval(family.graceMinutes * 60)) {
            state.night.status = .graceHold
            teenStates[teenId] = state
            return
        }

        if state.night.pushSentAt == nil {
            state.night.escalationStartedAt = now
            state.night.pushSentAt = now
            state.night.status = .escalating
            events.insert("T+0: time-sensitive push sent because \(teen.displayName) missed curfew.", at: 0)
            teenStates[teenId] = state
            return
        }
        if state.night.parent1CallAt == nil, now.timeIntervalSince(state.night.pushSentAt!) >= 120 {
            state.night.parent1CallAt = now
            events.insert("T+2: Twilio wake-up call placed to Parent 1 for \(teen.displayName).", at: 0)
            teenStates[teenId] = state
            return
        }
        if state.night.parent1CallAt != nil, state.night.parent2CallAt == nil,
           now.timeIntervalSince(state.night.parent1CallAt!) >= 120 {
            state.night.parent2CallAt = now
            events.insert("Parent 1 did not acknowledge. Twilio call placed to Parent 2 for \(teen.displayName).", at: 0)
        }
        teenStates[teenId] = state
    }

    private func bumpStreak(teenId: UUID) {
        guard let index = family.teens.firstIndex(where: { $0.id == teenId }) else { return }
        family.teens[index].onTimeStreak += 1
    }

    private func bootstrap() {
        let johnny = TeenProfile(id: johnnyId, displayName: "Johnny", weeknightCurfew: "22:30", weekendCurfew: "00:00", onTimeStreak: 12)
        let jayce = TeenProfile(id: jayceId, displayName: "Jayce", weeknightCurfew: "22:00", weekendCurfew: "23:30", onTimeStreak: 6)
        let solange = TeenProfile(
            id: solangeId,
            displayName: "Solange",
            weeknightCurfew: "23:00",
            weekendCurfew: "00:30",
            onTimeStreak: 9,
            trackingMode: .curfewWindow,
            privacyWindowMinutes: 30
        )
        family.members = [
            FamilyMember(id: parent1Id, displayName: "Scott", role: .parent, parentSlot: 1, phoneE164: "+15555550101"),
            FamilyMember(id: parent2Id, displayName: "Stephanie", role: .parent, parentSlot: 2, phoneE164: "+15555550102"),
            FamilyMember(id: johnnyId, displayName: "Johnny", role: .teen, parentSlot: nil, phoneE164: nil),
            FamilyMember(id: jayceId, displayName: "Jayce", role: .teen, parentSlot: nil, phoneE164: nil),
            FamilyMember(id: solangeId, displayName: "Solange", role: .teen, parentSlot: nil, phoneE164: nil)
        ]
        family.teens = [johnny, jayce, solange]
        family.homeLocations = [
            HomeLocation(id: primaryHomeId, label: "Primary Home", address: "18 Porchlight Lane", coordinate: family.home, radiusM: family.geofenceRadiusM, isPrimary: true),
            HomeLocation(id: momsHouseId, label: "Mom's House", address: "42 Maple Street", coordinate: Coordinate(lat: 37.7849, lng: -122.4094), radiusM: 150, isPrimary: false)
        ]
        family.caregivers = [
            Caregiver(id: scottId, displayName: "Scott", role: "Parent", phoneE164: "+15555550101", alertEnabled: true),
            Caregiver(id: stephanieId, displayName: "Stephanie", role: "Co-Parent", phoneE164: "+15555550102", alertEnabled: true),
            Caregiver(id: karaId, displayName: "Kara", role: "Caregiver", phoneE164: "+15555550103", alertEnabled: true)
        ]
        family.allHomeStreak = 6
        family.caregiverRoutes = [johnnyId, jayceId, solangeId].flatMap { teenId in
            [
                TeenCaregiverRoute(id: UUID(), teenId: teenId, homeLocationId: nil, parent1CaregiverId: scottId, parent2CaregiverId: stephanieId),
                TeenCaregiverRoute(id: UUID(), teenId: teenId, homeLocationId: momsHouseId, parent1CaregiverId: karaId, parent2CaregiverId: scottId)
            ]
        }
        teenStates = [
            johnnyId: makeState(teenId: johnnyId, battery: demoBattery(for: johnnyId), lat: demoLatitude(for: johnnyId)),
            jayceId: makeState(teenId: jayceId, battery: demoBattery(for: jayceId), lat: demoLatitude(for: jayceId)),
            solangeId: makeState(teenId: solangeId, battery: demoBattery(for: solangeId), lat: demoLatitude(for: solangeId))
        ]
        events = ["Demo family ready. Johnny, Jayce, and Solange have independent curfews. Mom's House is available for Jayce."]
        evaluate()
    }

    private func demoBattery(for teenId: UUID) -> Int {
        if teenId == jayceId { return 58 }
        if teenId == solangeId { return 73 }
        return 64
    }

    private func demoLatitude(for teenId: UUID) -> Double {
        if teenId == jayceId { return 37.8120 }
        if teenId == solangeId { return 37.8088 }
        return 37.8199
    }

    private func makeState(teenId: UUID, battery: Int, lat: Double) -> TeenNightState {
        let teen = teenProfile(for: teenId) ?? TeenProfile(id: teenId, displayName: "Teen", weeknightCurfew: "22:00", weekendCurfew: "23:30", onTimeStreak: 0)
        var state = TeenNightState(
            teenId: teenId,
            nightId: nil,
            heartbeat: HeartbeatSample(
                recordedAt: now,
                coordinate: Coordinate(lat: lat, lng: -122.4194),
                previous: Coordinate(lat: lat - 0.005, lng: -122.4194),
                heading: 0,
                speedMps: 1.2,
                batteryPercent: battery,
                locationEnabled: true
            ),
            night: NightRecord(
                nightDate: "2026-12-23",
                teenId: teenId,
                status: .pending,
                arrivedAt: nil,
                quietArrival: false,
                effectiveCurfew: now,
                nudgeSentAt: nil,
                offlineWarningSentAt: nil,
                graceStartedAt: nil,
                extensionMinutes: 0,
                escalationStartedAt: nil,
                pushSentAt: nil,
                parent1CallAt: nil,
                parent2CallAt: nil,
                acknowledgedAt: nil
            ),
            overrideClock: nil,
            pendingExtension: nil
        )
        state.night.effectiveCurfew = effectiveCurfewDate(for: teen, state: state)
        return state
    }

    private func effectiveCurfewDate(for teen: TeenProfile, state: TeenNightState) -> Date {
        let zone = TimeZone(identifier: family.timezone) ?? .current
        let nightDate = CurfewEngine.nightDate(now: now, timeZone: zone)
        let clock = CurfewEngine.effectiveClock(
            teen: teen,
            nightDate: nightDate,
            timeZone: zone,
            overrideClock: state.overrideClock
        )
        return CurfewEngine.curfewDate(
            nightDate: nightDate,
            clock: clock,
            timeZone: zone,
            extraMinutes: state.night.extensionMinutes
        )
    }

    private func updateState(_ teenId: UUID, mutate: (inout TeenNightState) -> Void) {
        var state = state(for: teenId)
        mutate(&state)
        teenStates[teenId] = state
    }

    private static func sampleEvening() -> Date {
        iso("2026-12-24T05:50:00Z") // 21:50 PT
    }

    private static func iso(_ value: String) -> Date {
        ISO8601DateFormatter().date(from: value) ?? Date()
    }

    static func timeString(_ date: Date, timeZoneIdentifier: String = "America/Los_Angeles") -> String {
        let zone = TimeZone(identifier: timeZoneIdentifier) ?? TimeZone(identifier: "America/Los_Angeles")!
        return CurfewEngine.displayTime(date, familyTimeZone: zone)
    }

    static func clockString(_ clock: String) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        guard let date = formatter.date(from: String(clock.prefix(5))) else { return clock }
        formatter.timeStyle = .short
        formatter.dateFormat = nil
        return formatter.string(from: date)
    }
}

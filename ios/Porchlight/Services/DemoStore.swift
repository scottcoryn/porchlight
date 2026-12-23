import Combine
import Foundation

@MainActor
final class DemoStore: ObservableObject {
    @Published var family: FamilySnapshot
    @Published var currentUserId: UUID
    @Published var role: FamilyRole
    @Published var heartbeat: HeartbeatSample
    @Published var night: NightRecord
    @Published var overrideClock: String?
    @Published var pendingExtension: ExtensionRequest?
    @Published var events: [String] = []
    @Published var now: Date

    let parent1Id = UUID()
    let parent2Id = UUID()
    let teenId = UUID()

    init() {
        let teen = TeenProfile(
            id: UUID(),
            displayName: "Maya",
            weeknightCurfew: "22:00",
            weekendCurfew: "23:30",
            onTimeStreak: 4
        )
        // Recreate with stable IDs after stored properties... Swift requires all stored properties initialized.
        // teenId is already initialized above; rebuild family with that id.
        let family = FamilySnapshot(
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
        self.family = family
        self.currentUserId = UUID()
        self.role = .parent
        self.now = DemoStore.sampleEvening()
        self.heartbeat = HeartbeatSample(
            recordedAt: DemoStore.sampleEvening(),
            coordinate: Coordinate(lat: 37.8199, lng: -122.4194),
            previous: Coordinate(lat: 37.8149, lng: -122.4194),
            heading: 0,
            speedMps: 1.2,
            batteryPercent: 64,
            locationEnabled: true
        )
        self.night = NightRecord(
            nightDate: "2026-12-23",
            teenId: teenId,
            status: .pending,
            arrivedAt: nil,
            quietArrival: false,
            effectiveCurfew: DemoStore.sampleCurfew(),
            nudgeSentAt: nil,
            offlineWarningSentAt: nil,
            graceStartedAt: nil,
            extensionMinutes: 0,
            escalationStartedAt: nil,
            pushSentAt: nil,
            parent1CallAt: nil,
            parent2CallAt: nil,
            acknowledgedAt: nil
        )
        bootstrap(teen: teen)
        applyRole(.parent)
    }

    var currentTeen: TeenProfile {
        family.teens.first ?? TeenProfile(id: teenId, displayName: "Maya", weeknightCurfew: "22:00", weekendCurfew: "23:30", onTimeStreak: 4)
    }

    var isHome: Bool {
        CurfewEngine.isHome(sample: heartbeat, home: family.home, radius: family.geofenceRadiusM)
    }

    var distanceMeters: Double? {
        guard let coordinate = heartbeat.coordinate else { return nil }
        return CurfewEngine.distanceMeters(from: coordinate, to: family.home)
    }

    func applyRole(_ role: FamilyRole) {
        self.role = role
        currentUserId = role == .parent ? parent1Id : teenId
    }

    func resetEvening() {
        now = DemoStore.sampleEvening()
        overrideClock = nil
        pendingExtension = nil
        heartbeat = HeartbeatSample(
            recordedAt: now,
            coordinate: Coordinate(lat: 37.8199, lng: -122.4194),
            previous: Coordinate(lat: 37.8149, lng: -122.4194),
            heading: 0,
            speedMps: 1.2,
            batteryPercent: 64,
            locationEnabled: true
        )
        night = NightRecord(
            nightDate: "2026-12-23",
            teenId: teenId,
            status: .pending,
            arrivedAt: nil,
            quietArrival: false,
            effectiveCurfew: DemoStore.sampleCurfew(),
            nudgeSentAt: nil,
            offlineWarningSentAt: nil,
            graceStartedAt: nil,
            extensionMinutes: 0,
            escalationStartedAt: nil,
            pushSentAt: nil,
            parent1CallAt: nil,
            parent2CallAt: nil,
            acknowledgedAt: nil
        )
        events = ["Evening reset. Maya is out, battery 64%."]
        evaluate()
    }

    func run(_ scenario: DemoScenario) {
        switch scenario {
        case .idle:
            resetEvening()
        case .onTimeArrival:
            resetEvening()
            now = DemoStore.sampleEvening().addingTimeInterval(8 * 60)
            arriveHome()
        case .graceBuffer:
            resetEvening()
            now = DemoStore.sampleCurfew()
            heartbeat = HeartbeatSample(
                recordedAt: now,
                coordinate: Coordinate(lat: 37.7850, lng: -122.4194),
                previous: Coordinate(lat: 37.7900, lng: -122.4194),
                heading: 180,
                speedMps: 1.6,
                batteryPercent: 41,
                locationEnabled: true
            )
            evaluate()
            events.insert("Curfew hit. Maya is 0.7 miles away and heading home — grace hold started.", at: 0)
        case .missedCurfew:
            resetEvening()
            now = DemoStore.sampleCurfew()
            evaluate()
            now = DemoStore.sampleCurfew().addingTimeInterval(2 * 60)
            evaluate()
            now = DemoStore.sampleCurfew().addingTimeInterval(4 * 60)
            night.parent1CallAt = DemoStore.sampleCurfew().addingTimeInterval(2 * 60)
            evaluate()
        case .lowBattery:
            resetEvening()
            now = DemoStore.sampleEvening().addingTimeInterval(-30 * 60)
            heartbeat.batteryPercent = 8
            heartbeat.recordedAt = now
            evaluate()
        }
    }

    func arriveHome() {
        heartbeat = HeartbeatSample(
            recordedAt: now,
            coordinate: Coordinate(lat: 37.77495, lng: -122.41945),
            previous: heartbeat.coordinate,
            heading: 180,
            speedMps: 0.3,
            batteryPercent: heartbeat.batteryPercent,
            locationEnabled: true
        )
        evaluate()
    }

    func requestExtension() {
        pendingExtension = ExtensionRequest(
            id: UUID(),
            teenId: teenId,
            teenName: currentTeen.displayName,
            requestedMinutes: 15,
            status: "pending",
            createdAt: now
        )
        events.insert("Maya requested a 15-minute extension.", at: 0)
    }

    func respondToExtension(approve: Bool) {
        guard var request = pendingExtension else { return }
        request.status = approve ? "approved" : "declined"
        pendingExtension = request
        if approve {
            night.extensionMinutes += 15
            night.effectiveCurfew = night.effectiveCurfew.addingTimeInterval(15 * 60)
            events.insert("Parent approved +15 minutes.", at: 0)
        } else {
            events.insert("Parent declined the extension.", at: 0)
        }
    }

    func setTonightOverride(_ clock: String?) {
        overrideClock = clock
        let zone = TimeZone(identifier: family.timezone) ?? .current
        let nightDate = CurfewEngine.nightDate(now: now, timeZone: zone)
        let clockValue = CurfewEngine.effectiveClock(
            teen: currentTeen,
            nightDate: nightDate,
            timeZone: zone,
            overrideClock: clock
        )
        night.effectiveCurfew = CurfewEngine.curfewDate(
            nightDate: nightDate,
            clock: clockValue,
            timeZone: zone,
            extraMinutes: night.extensionMinutes
        )
        events.insert(clock == nil ? "Tonight override cleared." : "Tonight only: curfew is \(clock!).", at: 0)
    }

    func acknowledge() {
        night.acknowledgedAt = now
        night.status = .acknowledged
        events.insert("Parent tapped I'm Awake. Escalation stopped.", at: 0)
    }

    func updateCurfews(weeknight: String, weekend: String) {
        guard var teen = family.teens.first else { return }
        teen.weeknightCurfew = weeknight
        teen.weekendCurfew = weekend
        family.teens = [teen]
    }

    func evaluate() {
        let zone = TimeZone(identifier: family.timezone) ?? .current
        if night.arrivedAt != nil && night.quietArrival { return }
        if night.acknowledgedAt != nil { return }

        if isHome {
            night.arrivedAt = now
            if now <= night.effectiveCurfew || night.graceStartedAt != nil {
                night.quietArrival = true
                night.status = now <= night.effectiveCurfew ? .arrivedOnTime : .arrivedDuringGrace
                bumpStreak()
                events.insert("Quiet arrival logged at \(Self.timeString(now)). No overnight parent alert.", at: 0)
            } else {
                night.quietArrival = false
                night.status = .arrivedLate
                events.insert("Maya arrived after curfew. Logged for the morning report.", at: 0)
            }
            return
        }

        if now < night.effectiveCurfew {
            let batteryLow = (heartbeat.batteryPercent ?? 100) < CurfewEngine.lowBatteryPercent
            let stale = now.timeIntervalSince(heartbeat.recordedAt) >= CurfewEngine.staleHeartbeatMinutes * 60
            if night.offlineWarningSentAt == nil && (batteryLow || stale || !heartbeat.locationEnabled) {
                night.offlineWarningSentAt = now
                events.insert("Parent warning: Maya is away and her phone may go quiet before curfew.", at: 0)
            }
            if night.effectiveCurfew.timeIntervalSince(now) <= CurfewEngine.nudgeLeadMinutes * 60,
               night.nudgeSentAt == nil {
                night.nudgeSentAt = now
                night.status = .nudgeSent
                events.insert("Teen nudge: 15 min until curfew — head home or request +15.", at: 0)
            }
            return
        }

        let withinMile = (distanceMeters ?? .greatestFiniteMagnitude) <= CurfewEngine.oneMileMeters
        let movingHome = CurfewEngine.headingHome(sample: heartbeat, home: family.home)
        if night.graceStartedAt == nil && withinMile && movingHome {
            night.graceStartedAt = now
            night.status = .graceHold
            events.insert("Grace buffer holding wake-up for \(family.graceMinutes) minutes.", at: 0)
            return
        }
        if let started = night.graceStartedAt,
           now < started.addingTimeInterval(TimeInterval(family.graceMinutes * 60)) {
            night.status = .graceHold
            return
        }

        if night.pushSentAt == nil {
            night.escalationStartedAt = now
            night.pushSentAt = now
            night.status = .escalating
            events.insert("T+0: time-sensitive push sent to Parent 1 and Parent 2.", at: 0)
            return
        }
        if night.parent1CallAt == nil, now.timeIntervalSince(night.pushSentAt!) >= 120 {
            night.parent1CallAt = now
            events.insert("T+2: Twilio wake-up call placed to Parent 1. Press 1 to acknowledge.", at: 0)
            return
        }
        if night.parent1CallAt != nil, night.parent2CallAt == nil,
           now.timeIntervalSince(night.parent1CallAt!) >= 120 {
            night.parent2CallAt = now
            events.insert("Parent 1 did not acknowledge. Twilio call placed to Parent 2.", at: 0)
        }
    }

    func sleepReport() -> [SleepReportRow] {
        [
            SleepReportRow(
                id: teenId,
                teenName: currentTeen.displayName,
                arrivedAt: night.arrivedAt,
                status: night.status,
                streak: currentTeen.onTimeStreak
            )
        ]
    }

    private func bumpStreak() {
        guard var teen = family.teens.first else { return }
        teen.onTimeStreak += 1
        family.teens = [teen]
    }

    private func bootstrap(teen: TeenProfile) {
        var teen = teen
        teen = TeenProfile(
            id: teenId,
            displayName: teen.displayName,
            weeknightCurfew: teen.weeknightCurfew,
            weekendCurfew: teen.weekendCurfew,
            onTimeStreak: teen.onTimeStreak
        )
        family.members = [
            FamilyMember(id: parent1Id, displayName: "Alex", role: .parent, parentSlot: 1, phoneE164: "+15555550101"),
            FamilyMember(id: parent2Id, displayName: "Jordan", role: .parent, parentSlot: 2, phoneE164: "+15555550102"),
            FamilyMember(id: teenId, displayName: "Maya", role: .teen, parentSlot: nil, phoneE164: nil)
        ]
        family.teens = [teen]
        night.teenId = teenId
        events = ["Demo family ready. Use the simulator controls to walk through a night."]
    }

    private static func sampleEvening() -> Date {
        iso("2026-12-24T05:50:00Z") // 21:50 PT
    }

    private static func sampleCurfew() -> Date {
        iso("2026-12-24T06:00:00Z") // 22:00 PT
    }

    private static func iso(_ value: String) -> Date {
        ISO8601DateFormatter().date(from: value) ?? Date()
    }

    static func timeString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.timeZone = TimeZone(identifier: "America/Los_Angeles")
        return formatter.string(from: date)
    }
}

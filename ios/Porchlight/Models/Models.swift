import Foundation
import CoreLocation

enum FamilyRole: String, Codable, CaseIterable, Identifiable {
    case parent
    case teen
    var id: String { rawValue }
    var title: String { self == .parent ? "Parent" : "Teen" }
}

enum NightStatus: String, Codable {
    case pending
    case nudgeSent = "nudge_sent"
    case graceHold = "grace_hold"
    case arrivedOnTime = "arrived_on_time"
    case arrivedDuringGrace = "arrived_during_grace"
    case missed
    case escalating
    case acknowledged
    case arrivedLate = "arrived_late"
    case leftAfterArrival = "left_after_arrival"

    var label: String {
        switch self {
        case .pending: return "Evening underway"
        case .nudgeSent: return "Curfew reminder sent"
        case .graceHold: return "Heading home"
        case .arrivedOnTime: return "Home on time"
        case .arrivedDuringGrace: return "Home during grace"
        case .missed: return "Curfew missed"
        case .escalating: return "Wake-up in progress"
        case .acknowledged: return "Parent acknowledged"
        case .arrivedLate: return "Arrived after curfew"
        case .leftAfterArrival: return "Left home after arriving"
        }
    }

    var emblemName: String {
        switch self {
        case .arrivedOnTime, .arrivedDuringGrace:
            return "StatusHomeSafe"
        case .graceHold, .nudgeSent:
            return "StatusHeadingHome"
        default:
            return "StatusOutTonight"
        }
    }

    var emblemLabel: String {
        switch self {
        case .arrivedOnTime, .arrivedDuringGrace:
            return "Home safe"
        case .graceHold, .nudgeSent:
            return "Heading home"
        case .leftAfterArrival:
            return "Left home!"
        default:
            return "Out tonight"
        }
    }

    var isArrivedHome: Bool {
        self == .arrivedOnTime || self == .arrivedDuringGrace || self == .arrivedLate
    }
}

enum TrackingMode: String, Codable, CaseIterable, Identifiable {
    case alwaysOn = "always_on"
    case curfewWindow = "curfew_window"
    var id: String { rawValue }
    var title: String {
        self == .alwaysOn ? "Always on" : "Curfew window only"
    }
}

struct Coordinate: Codable, Equatable {
    var lat: Double
    var lng: Double

    var clLocation: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: lat, longitude: lng)
    }
}

struct FamilyMember: Identifiable, Codable, Equatable {
    var id: UUID
    var displayName: String
    var role: FamilyRole
    var parentSlot: Int?
    var phoneE164: String?
}

struct TeenProfile: Identifiable, Codable, Equatable {
    var id: UUID
    var displayName: String
    var weeknightCurfew: String
    var weekendCurfew: String
    var onTimeStreak: Int
    var defaultHomeLocationId: UUID?
    var trackingMode: TrackingMode
    var privacyWindowMinutes: Int
    var alertOnLeaveAfterArrival: Bool

    init(
        id: UUID,
        displayName: String,
        weeknightCurfew: String,
        weekendCurfew: String,
        onTimeStreak: Int,
        defaultHomeLocationId: UUID? = nil,
        trackingMode: TrackingMode = .alwaysOn,
        privacyWindowMinutes: Int = 30,
        alertOnLeaveAfterArrival: Bool = true
    ) {
        self.id = id
        self.displayName = displayName
        self.weeknightCurfew = weeknightCurfew
        self.weekendCurfew = weekendCurfew
        self.onTimeStreak = onTimeStreak
        self.defaultHomeLocationId = defaultHomeLocationId
        self.trackingMode = trackingMode
        self.privacyWindowMinutes = privacyWindowMinutes
        self.alertOnLeaveAfterArrival = alertOnLeaveAfterArrival
    }
}

struct HomeLocation: Identifiable, Codable, Equatable {
    var id: UUID
    var label: String
    var address: String
    var coordinate: Coordinate
    var radiusM: Double
    var isPrimary: Bool
}

struct Caregiver: Identifiable, Codable, Equatable {
    var id: UUID
    var userId: UUID? = nil
    var displayName: String
    var role: String
    var phoneE164: String?
    var alertEnabled: Bool
}

struct TeenCaregiverRoute: Identifiable, Codable, Equatable {
    var id: UUID
    var teenId: UUID
    var homeLocationId: UUID?
    var parent1CaregiverId: UUID?
    var parent2CaregiverId: UUID?
}

struct ResolvedDestination: Equatable {
    var homeLocationId: UUID?
    var label: String
    var address: String
    var coordinate: Coordinate
    var radiusM: Double
    var source: String
}

struct FamilySnapshot: Codable, Equatable {
    var id: UUID
    var name: String
    var homeAddress: String
    var home: Coordinate
    var geofenceRadiusM: Double
    var graceMinutes: Int
    var timezone: String
    var inviteCode: String
    var twilioAlertNumber: String
    var members: [FamilyMember]
    var teens: [TeenProfile]
    var homeLocations: [HomeLocation]
    var caregivers: [Caregiver]
    var caregiverRoutes: [TeenCaregiverRoute]
    var allHomeStreak: Int

    init(
        id: UUID,
        name: String,
        homeAddress: String,
        home: Coordinate,
        geofenceRadiusM: Double,
        graceMinutes: Int,
        timezone: String,
        inviteCode: String,
        twilioAlertNumber: String,
        members: [FamilyMember],
        teens: [TeenProfile],
        homeLocations: [HomeLocation] = [],
        caregivers: [Caregiver] = [],
        caregiverRoutes: [TeenCaregiverRoute] = [],
        allHomeStreak: Int = 0
    ) {
        self.id = id
        self.name = name
        self.homeAddress = homeAddress
        self.home = home
        self.geofenceRadiusM = geofenceRadiusM
        self.graceMinutes = graceMinutes
        self.timezone = timezone
        self.inviteCode = inviteCode
        self.twilioAlertNumber = twilioAlertNumber
        self.members = members
        self.teens = teens
        self.homeLocations = homeLocations
        self.caregivers = caregivers
        self.caregiverRoutes = caregiverRoutes
        self.allHomeStreak = allHomeStreak
    }
}

struct HeartbeatSample: Codable, Equatable {
    var recordedAt: Date
    var coordinate: Coordinate?
    var previous: Coordinate?
    var heading: Double?
    var speedMps: Double?
    var batteryPercent: Int?
    var locationEnabled: Bool
}

struct NightRecord: Codable, Equatable {
    var nightDate: String
    var teenId: UUID
    var status: NightStatus
    var arrivedAt: Date?
    var quietArrival: Bool
    var effectiveCurfew: Date
    var nudgeSentAt: Date?
    var offlineWarningSentAt: Date?
    var graceStartedAt: Date?
    var extensionMinutes: Int
    var escalationStartedAt: Date?
    var pushSentAt: Date?
    var parent1CallAt: Date?
    var parent2CallAt: Date?
    var acknowledgedAt: Date?
    var leftAfterArrivalAt: Date?
    var overrideDestinationLabel: String?
    var overrideDestinationAddress: String?
    var overrideCoordinate: Coordinate?
    var overrideRadiusM: Double?
    var overrideExpiresAt: Date?

    init(
        nightDate: String,
        teenId: UUID,
        status: NightStatus,
        arrivedAt: Date?,
        quietArrival: Bool,
        effectiveCurfew: Date,
        nudgeSentAt: Date?,
        offlineWarningSentAt: Date?,
        graceStartedAt: Date?,
        extensionMinutes: Int,
        escalationStartedAt: Date?,
        pushSentAt: Date?,
        parent1CallAt: Date?,
        parent2CallAt: Date?,
        acknowledgedAt: Date?,
        leftAfterArrivalAt: Date? = nil,
        overrideDestinationLabel: String? = nil,
        overrideDestinationAddress: String? = nil,
        overrideCoordinate: Coordinate? = nil,
        overrideRadiusM: Double? = nil,
        overrideExpiresAt: Date? = nil
    ) {
        self.nightDate = nightDate
        self.teenId = teenId
        self.status = status
        self.arrivedAt = arrivedAt
        self.quietArrival = quietArrival
        self.effectiveCurfew = effectiveCurfew
        self.nudgeSentAt = nudgeSentAt
        self.offlineWarningSentAt = offlineWarningSentAt
        self.graceStartedAt = graceStartedAt
        self.extensionMinutes = extensionMinutes
        self.escalationStartedAt = escalationStartedAt
        self.pushSentAt = pushSentAt
        self.parent1CallAt = parent1CallAt
        self.parent2CallAt = parent2CallAt
        self.acknowledgedAt = acknowledgedAt
        self.leftAfterArrivalAt = leftAfterArrivalAt
        self.overrideDestinationLabel = overrideDestinationLabel
        self.overrideDestinationAddress = overrideDestinationAddress
        self.overrideCoordinate = overrideCoordinate
        self.overrideRadiusM = overrideRadiusM
        self.overrideExpiresAt = overrideExpiresAt
    }
}

struct ExtensionRequest: Identifiable, Codable, Equatable {
    var id: UUID
    var teenId: UUID
    var teenName: String
    var requestedMinutes: Int
    var status: String
    var createdAt: Date
}

struct SleepReportRow: Identifiable, Equatable {
    var id: UUID
    var teenName: String
    var arrivedAt: Date?
    var status: NightStatus
    var streak: Int
}

/// Independent overnight state for one teen.
struct TeenNightState: Identifiable, Equatable {
    var id: UUID { teenId }
    var teenId: UUID
    var nightId: UUID?
    var heartbeat: HeartbeatSample
    var night: NightRecord
    var overrideClock: String?
    var pendingExtension: ExtensionRequest?
}

enum SleepHeroKind: Equatable {
    case allSafe
    case summary(String)
    case inProgress
}

struct SleepHeroSummary: Equatable {
    var kind: SleepHeroKind
    var title: String
    var detail: String

    static func make(from rows: [SleepReportRow]) -> SleepHeroSummary {
        guard !rows.isEmpty else {
            return SleepHeroSummary(
                kind: .inProgress,
                title: "Tonight's check-ins in progress",
                detail: "Arrival times will land here once the night is underway."
            )
        }

        let onTime = rows.filter { $0.status == .arrivedOnTime || $0.status == .arrivedDuringGrace }
        let alerted = rows.filter {
            $0.status == .arrivedLate || $0.status == .missed || $0.status == .escalating || $0.status == .acknowledged || $0.status == .leftAfterArrival
        }
        let stillOut = rows.filter { $0.arrivedAt == nil && !alerted.contains($0) }

        if onTime.count == rows.count {
            return SleepHeroSummary(
                kind: .allSafe,
                title: "Everyone home safe and on time",
                detail: "The night stayed quiet. No wake-up call was needed."
            )
        }

        if !alerted.isEmpty {
            let title = onTime.isEmpty
                ? "Curfew alert triggered last night"
                : "\(onTime.count) of \(rows.count) home on time"
            return SleepHeroSummary(
                kind: .summary(title),
                title: title,
                detail: "Open each teen below for arrival time, status, and streak."
            )
        }

        if !stillOut.isEmpty || onTime.count < rows.count {
            return SleepHeroSummary(
                kind: .inProgress,
                title: "Tonight's check-ins in progress",
                detail: "Porchlight is still waiting on tonight's arrivals."
            )
        }

        return SleepHeroSummary(
            kind: .inProgress,
            title: "Tonight's check-ins in progress",
            detail: "Porchlight is still waiting on tonight's arrivals."
        )
    }
}

enum MorningReportClock {
    static let defaultTime = "07:00"
    static let slots: [String] = {
        var values: [String] = []
        for hour in 5...10 {
            for minute in [0, 15, 30, 45] {
                if hour == 10 && minute > 0 { continue }
                values.append(String(format: "%02d:%02d", hour, minute))
            }
        }
        return values
    }()

    static func display(_ clock: String) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        guard let date = formatter.date(from: String(clock.prefix(5))) else { return clock }
        formatter.dateFormat = "h:mm a"
        return formatter.string(from: date)
    }

    static func normalized(_ clock: String) -> String {
        let prefix = String(clock.prefix(5))
        return slots.contains(prefix) ? prefix : defaultTime
    }
}

enum DemoScenario: String, CaseIterable, Identifiable {
    case idle
    case onTimeArrival
    case allHomeOnTime
    case graceBuffer
    case missedCurfew
    case lowBattery
    case momsHouse
    case sleepoverPin
    case leftAfterArriving
    var id: String { rawValue }
    var title: String {
        switch self {
        case .idle: return "Reset evening"
        case .onTimeArrival: return "On-time arrival"
        case .allHomeOnTime: return "All Home On Time"
        case .graceBuffer: return "Heading-home grace"
        case .missedCurfew: return "Missed curfew"
        case .lowBattery: return "Low battery warning"
        case .momsHouse: return "Jayce at Mom's House"
        case .sleepoverPin: return "Sleepover pin tonight"
        case .leftAfterArriving: return "Simulate Left After Arriving"
        }
    }
}

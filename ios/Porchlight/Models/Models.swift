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
        }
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

enum DemoScenario: String, CaseIterable, Identifiable {
    case idle
    case onTimeArrival
    case graceBuffer
    case missedCurfew
    case lowBattery
    var id: String { rawValue }
    var title: String {
        switch self {
        case .idle: return "Reset evening"
        case .onTimeArrival: return "On-time arrival"
        case .graceBuffer: return "Heading-home grace"
        case .missedCurfew: return "Missed curfew"
        case .lowBattery: return "Low battery warning"
        }
    }
}

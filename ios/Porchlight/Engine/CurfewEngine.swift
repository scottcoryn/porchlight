import Foundation
import CoreLocation

enum CurfewEngine {
    static let oneMileMeters = 1609.344
    static let nudgeLeadMinutes = 15.0
    static let staleHeartbeatMinutes = 20.0
    static let lowBatteryPercent = 10

    static func distanceMeters(from: Coordinate, to: Coordinate) -> Double {
        let a = CLLocation(latitude: from.lat, longitude: from.lng)
        let b = CLLocation(latitude: to.lat, longitude: to.lng)
        return a.distance(from: b)
    }

    static func isHome(sample: HeartbeatSample?, home: Coordinate, radius: Double) -> Bool {
        guard let coordinate = sample?.coordinate else { return false }
        return distanceMeters(from: coordinate, to: home) <= radius
    }

    static func headingHome(sample: HeartbeatSample?, home: Coordinate) -> Bool {
        guard let sample, let current = sample.coordinate else { return false }
        if let previous = sample.previous {
            let before = distanceMeters(from: previous, to: home)
            let now = distanceMeters(from: current, to: home)
            if now + 15 < before { return true }
        }
        if let heading = sample.heading, heading >= 0 {
            let bearing = bearingDegrees(from: current, to: home)
            if headingDelta(heading, bearing) <= 50 { return true }
        }
        return false
    }

    static func nightDate(now: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let hour = calendar.component(.hour, from: now)
        let date = hour < 5 ? calendar.date(byAdding: .day, value: -1, to: now) ?? now : now
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func isWeekendNight(_ nightDate: String, timeZone: TimeZone) -> Bool {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: nightDate) else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let weekday = calendar.component(.weekday, from: date)
        return weekday == 6 || weekday == 7 // Friday, Saturday
    }

    static func curfewDate(nightDate: String, clock: String, timeZone: TimeZone, extraMinutes: Int) -> Date {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        let hour = Int(clock.prefix(2)) ?? 0
        var civilDate = nightDate
        if hour < 5, let start = formatter.date(from: "\(nightDate) 12:00") {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            if let next = calendar.date(byAdding: .day, value: 1, to: start) {
                let parts = calendar.dateComponents([.year, .month, .day], from: next)
                civilDate = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
            }
        }
        let base = formatter.date(from: "\(civilDate) \(String(clock.prefix(5)))") ?? Date()
        return base.addingTimeInterval(TimeInterval(extraMinutes * 60))
    }

    /// Format an instant in the family timezone. Adds the zone abbreviation when the device zone differs.
    static func displayTime(
        _ date: Date,
        familyTimeZone: TimeZone,
        deviceTimeZone: TimeZone = .current
    ) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = familyTimeZone
        formatter.dateFormat = "h:mm a"
        let clock = formatter.string(from: date)
        guard familyTimeZone.identifier != deviceTimeZone.identifier else { return clock }
        let abbreviation = familyTimeZone.abbreviation(for: date) ?? familyTimeZone.identifier
        return "\(clock) \(abbreviation)"
    }

    static func displayClock(
        _ clock: String,
        nightDate: String,
        familyTimeZone: TimeZone,
        deviceTimeZone: TimeZone = .current
    ) -> String {
        let date = curfewDate(nightDate: nightDate, clock: clock, timeZone: familyTimeZone, extraMinutes: 0)
        return displayTime(date, familyTimeZone: familyTimeZone, deviceTimeZone: deviceTimeZone)
    }

    static func effectiveClock(teen: TeenProfile, nightDate: String, timeZone: TimeZone, overrideClock: String?) -> String {
        if let overrideClock { return overrideClock }
        return isWeekendNight(nightDate, timeZone: timeZone) ? teen.weekendCurfew : teen.weeknightCurfew
    }

    static func countdownText(until date: Date, now: Date) -> String {
        let remaining = max(0, date.timeIntervalSince(now))
        let hours = Int(remaining) / 3600
        let minutes = (Int(remaining) % 3600) / 60
        if hours > 0 { return "\(hours)h \(minutes)m" }
        return "\(minutes)m"
    }

    private static func bearingDegrees(from: Coordinate, to: Coordinate) -> Double {
        let lat1 = from.lat * .pi / 180
        let lat2 = to.lat * .pi / 180
        let dLng = (to.lng - from.lng) * .pi / 180
        let y = sin(dLng) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLng)
        return (atan2(y, x) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
    }

    private static func headingDelta(_ a: Double, _ b: Double) -> Double {
        let raw = abs(a - b).truncatingRemainder(dividingBy: 360)
        return raw > 180 ? 360 - raw : raw
    }
}

import XCTest
@testable import Porchlight

final class CurfewEngineTests: XCTestCase {
    func testWeekendNightsAreFridayAndSaturday() {
        let zone = TimeZone(identifier: "America/Los_Angeles")!
        XCTAssertTrue(CurfewEngine.isWeekendNight("2026-12-25", timeZone: zone))
        XCTAssertTrue(CurfewEngine.isWeekendNight("2026-12-26", timeZone: zone))
        XCTAssertFalse(CurfewEngine.isWeekendNight("2026-12-23", timeZone: zone))
    }

    func testStreetAddressPrecheckRejectsFuzzyNonStreetInput() {
        XCTAssertFalse(AddressGeocoder.looksLikeStreetAddress("Not an address"))
        XCTAssertFalse(AddressGeocoder.looksLikeStreetAddress("Mom's House"))
        XCTAssertTrue(AddressGeocoder.looksLikeStreetAddress("123 Main St, South Bend, IN"))
        XCTAssertTrue(AddressGeocoder.looksLikeStreetAddress("9 Oak Court"))
    }

    func testHomeGeofenceUsesConfiguredRadius() {
        let home = Coordinate(lat: 37.7749, lng: -122.4194)
        let sample = HeartbeatSample(
            recordedAt: Date(),
            coordinate: Coordinate(lat: 37.77495, lng: -122.41945),
            previous: nil,
            heading: nil,
            speedMps: nil,
            batteryPercent: 80,
            locationEnabled: true
        )
        XCTAssertTrue(CurfewEngine.isHome(sample: sample, home: home, radius: 150))
    }
}

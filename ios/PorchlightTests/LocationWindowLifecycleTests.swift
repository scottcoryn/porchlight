import CoreLocation
import XCTest
@testable import Porchlight

@MainActor
final class LocationWindowLifecycleTests: XCTestCase {
    func testCurfewWindowMonitoringStartsWhenWindowOpensWithoutAnotherRefresh() {
        let clock = FakeLocationClock(now: Date(timeIntervalSince1970: 1_800_000_000))
        let manager = FakeLocationManager()
        let scheduler = ManualWindowScheduler()
        let service = LocationService(manager: manager, clock: clock, scheduler: scheduler)
        let curfewAt = clock.now.addingTimeInterval(40 * 60)
        let windowStart = curfewAt.addingTimeInterval(-30 * 60)

        service.startMonitoring(
            home: Coordinate(lat: 37.77, lng: -122.42),
            radius: 150,
            trackingMode: .curfewWindow,
            privacyWindowMinutes: 30,
            curfewAt: curfewAt,
            arrivedAt: nil,
            alertOnLeaveAfterArrival: true
        )

        XCTAssertFalse(manager.isMonitoringSignificantChanges)
        XCTAssertTrue(manager.monitoredRegions.isEmpty)
        XCTAssertEqual(scheduler.scheduledAt, windowStart)

        clock.now = windowStart
        XCTAssertFalse(manager.isMonitoringSignificantChanges, "Advancing the clock alone does not start monitoring until the scheduled window evaluation runs")

        scheduler.fire()

        XCTAssertTrue(manager.isMonitoringSignificantChanges)
        XCTAssertEqual(manager.monitoredRegions.count, 1)
        XCTAssertNil(scheduler.scheduledAt)
    }

    func testAlwaysOnMonitoringStartsBeforeTheCurfewWindow() {
        let clock = FakeLocationClock(now: Date(timeIntervalSince1970: 1_800_000_000))
        let manager = FakeLocationManager()
        let scheduler = ManualWindowScheduler()
        let service = LocationService(manager: manager, clock: clock, scheduler: scheduler)

        service.startMonitoring(
            home: Coordinate(lat: 37.77, lng: -122.42),
            radius: 150,
            trackingMode: .alwaysOn,
            privacyWindowMinutes: 30,
            curfewAt: clock.now.addingTimeInterval(3 * 3600),
            arrivedAt: nil,
            alertOnLeaveAfterArrival: true
        )

        XCTAssertTrue(manager.isMonitoringSignificantChanges)
        XCTAssertEqual(manager.monitoredRegions.count, 1)
        XCTAssertNil(scheduler.scheduledAt)
    }

    func testStoppingMonitoringCancelsAPendingWindowOpen() {
        let clock = FakeLocationClock(now: Date(timeIntervalSince1970: 1_800_000_000))
        let manager = FakeLocationManager()
        let scheduler = ManualWindowScheduler()
        let service = LocationService(manager: manager, clock: clock, scheduler: scheduler)
        let curfewAt = clock.now.addingTimeInterval(40 * 60)

        service.startMonitoring(
            home: Coordinate(lat: 37.77, lng: -122.42),
            radius: 150,
            trackingMode: .curfewWindow,
            privacyWindowMinutes: 30,
            curfewAt: curfewAt,
            arrivedAt: nil,
            alertOnLeaveAfterArrival: true
        )
        XCTAssertNotNil(scheduler.scheduledAt)

        service.stopMonitoring()
        clock.now = curfewAt
        scheduler.fire()

        XCTAssertNil(scheduler.scheduledAt)
        XCTAssertFalse(manager.isMonitoringSignificantChanges)
        XCTAssertTrue(manager.monitoredRegions.isEmpty)
    }
}

private final class FakeLocationClock: LocationClock {
    var now: Date

    init(now: Date) {
        self.now = now
    }
}

private final class ManualWindowScheduler: WindowScheduling {
    private(set) var scheduledAt: Date?
    private var work: (() -> Void)?

    func schedule(at date: Date, now: Date, work: @escaping () -> Void) {
        scheduledAt = date
        self.work = work
        _ = now
    }

    func cancel() {
        scheduledAt = nil
        work = nil
    }

    func fire() {
        let pending = work
        scheduledAt = nil
        work = nil
        pending?()
    }
}

private final class FakeLocationManager: LocationManaging {
    weak var delegate: CLLocationManagerDelegate?
    var allowsBackgroundLocationUpdates = false
    var pausesLocationUpdatesAutomatically = true
    var desiredAccuracy: CLLocationAccuracy = kCLLocationAccuracyBest
    var activityType: CLActivityType = .other
    var authorizationStatus: CLAuthorizationStatus = .authorizedAlways
    private(set) var monitoredRegions: Set<CLRegion> = []
    private(set) var isMonitoringSignificantChanges = false

    func requestAlwaysAuthorization() {}

    func startMonitoringSignificantLocationChanges() {
        isMonitoringSignificantChanges = true
    }

    func stopMonitoringSignificantLocationChanges() {
        isMonitoringSignificantChanges = false
    }

    func startUpdatingHeading() {}
    func stopUpdatingHeading() {}

    func startMonitoring(for region: CLRegion) {
        monitoredRegions.insert(region)
    }

    func stopMonitoring(for region: CLRegion) {
        monitoredRegions.remove(region)
    }

    func requestLocation() {}
}

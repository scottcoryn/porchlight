import Combine
import CoreLocation
import Foundation
import UIKit

protocol LocationClock {
    var now: Date { get }
}

struct SystemLocationClock: LocationClock {
    var now: Date { Date() }
}

protocol LocationManaging: AnyObject {
    var delegate: CLLocationManagerDelegate? { get set }
    var monitoredRegions: Set<CLRegion> { get }
    var authorizationStatus: CLAuthorizationStatus { get }
    var allowsBackgroundLocationUpdates: Bool { get set }
    var pausesLocationUpdatesAutomatically: Bool { get set }
    var desiredAccuracy: CLLocationAccuracy { get set }
    var activityType: CLActivityType { get set }

    func requestAlwaysAuthorization()
    func startMonitoringSignificantLocationChanges()
    func stopMonitoringSignificantLocationChanges()
    func startUpdatingHeading()
    func stopUpdatingHeading()
    func startMonitoring(for region: CLRegion)
    func stopMonitoring(for region: CLRegion)
    func requestLocation()
}

extension CLLocationManager: LocationManaging {}

protocol WindowScheduling: AnyObject {
    func schedule(at date: Date, now: Date, work: @escaping () -> Void)
    func cancel()
}

final class TimerWindowScheduler: WindowScheduling {
    private var timer: Timer?

    func schedule(at date: Date, now: Date, work: @escaping () -> Void) {
        cancel()
        let interval = max(date.timeIntervalSince(now), 0)
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { _ in
            work()
        }
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
    }
}

@MainActor
final class LocationService: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var lastSample: HeartbeatSample?
    @Published var authorization: CLAuthorizationStatus = .notDetermined
    @Published var headingHome = false
    @Published var distanceToHome: Double?

    private let manager: LocationManaging
    private let clock: LocationClock
    private let scheduler: WindowScheduling
    private var home: Coordinate?
    private var radius: Double = 150
    private var trackingMode: TrackingMode = .alwaysOn
    private var privacyWindowMinutes = 30
    private var curfewAt: Date?
    private var arrivedAt: Date?
    private var alertOnLeaveAfterArrival = true
    var onHeartbeat: ((HeartbeatSample) -> Void)?

    override init() {
        self.manager = CLLocationManager()
        self.clock = SystemLocationClock()
        self.scheduler = TimerWindowScheduler()
        super.init()
        configureManager()
    }

    init(
        manager: LocationManaging,
        clock: LocationClock,
        scheduler: WindowScheduling
    ) {
        self.manager = manager
        self.clock = clock
        self.scheduler = scheduler
        super.init()
        configureManager()
    }

    private func configureManager() {
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        let backgroundModes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] ?? []
        if backgroundModes.contains("location") {
            manager.allowsBackgroundLocationUpdates = true
        }
        manager.pausesLocationUpdatesAutomatically = false
        manager.activityType = .other
        UIDevice.current.isBatteryMonitoringEnabled = true
    }

    func requestPermissions() {
        manager.requestAlwaysAuthorization()
    }

    func startMonitoring(home: Coordinate, radius: Double) {
        startMonitoring(
            home: home,
            radius: radius,
            trackingMode: trackingMode,
            privacyWindowMinutes: privacyWindowMinutes,
            curfewAt: curfewAt,
            arrivedAt: arrivedAt,
            alertOnLeaveAfterArrival: alertOnLeaveAfterArrival
        )
    }

    func startMonitoring(
        home: Coordinate,
        radius: Double,
        trackingMode: TrackingMode,
        privacyWindowMinutes: Int,
        curfewAt: Date?,
        arrivedAt: Date?,
        alertOnLeaveAfterArrival: Bool
    ) {
        self.home = home
        self.radius = radius
        self.trackingMode = trackingMode
        self.privacyWindowMinutes = privacyWindowMinutes
        self.curfewAt = curfewAt
        self.arrivedAt = arrivedAt
        self.alertOnLeaveAfterArrival = alertOnLeaveAfterArrival
        applyTrackingPolicy()
    }

    func updateArrival(_ arrivedAt: Date?) {
        self.arrivedAt = arrivedAt
        applyTrackingPolicy()
    }

    func reevaluateTrackingPolicy() {
        applyTrackingPolicy()
    }

    private func applyTrackingPolicy() {
        guard let home else { return }
        scheduler.cancel()
        let teen = TeenProfile(
            id: UUID(),
            displayName: "Teen",
            weeknightCurfew: "22:00",
            weekendCurfew: "23:30",
            onTimeStreak: 0,
            trackingMode: trackingMode,
            privacyWindowMinutes: privacyWindowMinutes,
            alertOnLeaveAfterArrival: alertOnLeaveAfterArrival
        )
        let now = clock.now
        let resolvedCurfew = curfewAt ?? Date.distantFuture
        let shouldMonitor = DestinationResolver.shouldMonitorLocation(
            teen: teen,
            now: now,
            curfewAt: resolvedCurfew,
            arrivedAt: arrivedAt
        )
        manager.stopMonitoringSignificantLocationChanges()
        manager.stopUpdatingHeading()
        for region in manager.monitoredRegions {
            manager.stopMonitoring(for: region)
        }
        let region = CLCircularRegion(center: home.clLocation, radius: radius, identifier: "porchlight.home")
        region.notifyOnEntry = true
        region.notifyOnExit = true
        if shouldMonitor {
            manager.startMonitoringSignificantLocationChanges()
            manager.startUpdatingHeading()
            manager.startMonitoring(for: region)
            manager.requestLocation()
        } else if arrivedAt != nil && alertOnLeaveAfterArrival {
            manager.startMonitoring(for: region)
        } else if trackingMode == .curfewWindow, arrivedAt == nil {
            let windowStart = resolvedCurfew.addingTimeInterval(TimeInterval(-privacyWindowMinutes * 60))
            if now < windowStart {
                scheduler.schedule(at: windowStart, now: now) { [weak self] in
                    MainActor.assumeIsolated {
                        self?.applyTrackingPolicy()
                    }
                }
            }
        }
    }

    func stopMonitoring() {
        scheduler.cancel()
        manager.stopMonitoringSignificantLocationChanges()
        manager.stopUpdatingHeading()
        for region in manager.monitoredRegions {
            manager.stopMonitoring(for: region)
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorization = manager.authorizationStatus
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        publish(location: location, sourceHint: "update")
    }

    func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        manager.requestLocation()
    }

    func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
        manager.requestLocation()
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        publishHeartbeat(locationEnabled: manager.authorizationStatus == .authorizedAlways || manager.authorizationStatus == .authorizedWhenInUse)
    }

    private func publish(location: CLLocation, sourceHint: String) {
        let previous = lastSample?.coordinate
        let coordinate = Coordinate(lat: location.coordinate.latitude, lng: location.coordinate.longitude)
        if let home {
            distanceToHome = CurfewEngine.distanceMeters(from: coordinate, to: home)
        }
        let sample = HeartbeatSample(
            recordedAt: clock.now,
            coordinate: coordinate,
            previous: previous,
            heading: location.course >= 0 ? location.course : lastSample?.heading,
            speedMps: location.speed >= 0 ? location.speed : nil,
            batteryPercent: batteryPercent(),
            locationEnabled: true
        )
        lastSample = sample
        if let home {
            headingHome = CurfewEngine.headingHome(sample: sample, home: home)
        }
        onHeartbeat?(sample)
        _ = sourceHint
    }

    private func publishHeartbeat(locationEnabled: Bool) {
        let sample = HeartbeatSample(
            recordedAt: clock.now,
            coordinate: lastSample?.coordinate,
            previous: lastSample?.previous,
            heading: lastSample?.heading,
            speedMps: lastSample?.speedMps,
            batteryPercent: batteryPercent(),
            locationEnabled: locationEnabled
        )
        lastSample = sample
        onHeartbeat?(sample)
    }

    private func batteryPercent() -> Int? {
        let level = UIDevice.current.batteryLevel
        guard level >= 0 else { return nil }
        return Int((level * 100).rounded())
    }
}

import Combine
import CoreLocation
import Foundation
import UIKit

@MainActor
final class LocationService: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var lastSample: HeartbeatSample?
    @Published var authorization: CLAuthorizationStatus = .notDetermined
    @Published var headingHome = false
    @Published var distanceToHome: Double?

    private let manager = CLLocationManager()
    private var home: Coordinate?
    private var radius: Double = 150
    var onHeartbeat: ((HeartbeatSample) -> Void)?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.allowsBackgroundLocationUpdates = true
        manager.pausesLocationUpdatesAutomatically = false
        manager.activityType = .other
        UIDevice.current.isBatteryMonitoringEnabled = true
    }

    func requestPermissions() {
        manager.requestAlwaysAuthorization()
    }

    func startMonitoring(home: Coordinate, radius: Double) {
        self.home = home
        self.radius = radius
        manager.startMonitoringSignificantLocationChanges()
        manager.startUpdatingHeading()
        let region = CLCircularRegion(center: home.clLocation, radius: radius, identifier: "porchlight.home")
        region.notifyOnEntry = true
        region.notifyOnExit = true
        manager.startMonitoring(for: region)
        manager.requestLocation()
    }

    func stopMonitoring() {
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
            recordedAt: Date(),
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
            recordedAt: Date(),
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

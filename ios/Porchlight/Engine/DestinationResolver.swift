import Foundation

enum DestinationResolver {
    static func resolve(
        now: Date,
        teen: TeenProfile,
        family: FamilySnapshot,
        night: NightRecord?
    ) -> ResolvedDestination {
        if let night,
           let coordinate = night.overrideCoordinate,
           night.overrideExpiresAt == nil || now < night.overrideExpiresAt! {
            return ResolvedDestination(
                homeLocationId: nil,
                label: night.overrideDestinationLabel?.isEmpty == false
                    ? night.overrideDestinationLabel!
                    : "Sleepover",
                address: night.overrideDestinationAddress ?? "",
                coordinate: coordinate,
                radiusM: night.overrideRadiusM ?? family.geofenceRadiusM,
                source: "sleepover"
            )
        }

        if let defaultId = teen.defaultHomeLocationId,
           let home = family.homeLocations.first(where: { $0.id == defaultId }) {
            return ResolvedDestination(
                homeLocationId: home.id,
                label: home.label,
                address: home.address,
                coordinate: home.coordinate,
                radiusM: home.radiusM,
                source: home.isPrimary ? "primary" : "teen_default"
            )
        }

        if let primary = family.homeLocations.first(where: { $0.isPrimary }) {
            return ResolvedDestination(
                homeLocationId: primary.id,
                label: primary.label,
                address: primary.address,
                coordinate: primary.coordinate,
                radiusM: primary.radiusM,
                source: "primary"
            )
        }

        return ResolvedDestination(
            homeLocationId: nil,
            label: "Home",
            address: family.homeAddress,
            coordinate: family.home,
            radiusM: family.geofenceRadiusM,
            source: "primary"
        )
    }

    static func shouldMonitorLocation(
        teen: TeenProfile,
        now: Date,
        curfewAt: Date,
        arrivedAt: Date?
    ) -> Bool {
        if teen.trackingMode == .alwaysOn { return true }
        if arrivedAt != nil { return teen.alertOnLeaveAfterArrival }
        let windowStart = curfewAt.addingTimeInterval(TimeInterval(-teen.privacyWindowMinutes * 60))
        return now >= windowStart
    }

    static func route(
        teenId: UUID,
        destination: ResolvedDestination,
        family: FamilySnapshot
    ) -> (parent1: Caregiver?, parent2: Caregiver?) {
        let routes = family.caregiverRoutes.filter { $0.teenId == teenId }
        let homeRoute = destination.homeLocationId.flatMap { homeId in
            routes.first { $0.homeLocationId == homeId }
        }
        let defaultRoute = routes.first { $0.homeLocationId == nil }
        let chosen = homeRoute ?? defaultRoute
        let parent1 = family.caregivers.first { $0.id == chosen?.parent1CaregiverId && $0.alertEnabled }
            ?? family.caregivers.first { $0.role == "Parent" }
        let parent2 = family.caregivers.first { $0.id == chosen?.parent2CaregiverId && $0.alertEnabled }
            ?? family.caregivers.first { $0.role == "Co-Parent" }
        return (parent1, parent2)
    }
}

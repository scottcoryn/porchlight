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

    func testStructuredAddressRequiresStreetCityStateAndZIP() {
        var address = StructuredAddress()
        XCTAssertEqual(address.validationMessage, "Enter street address, city, state, and ZIP.")
        address.street = "1 Dr Carlton B Goodlett Pl"
        address.city = "San Francisco"
        address.state = "CA"
        address.zip = "94102"
        XCTAssertNil(address.validationMessage)
        XCTAssertEqual(address.composed, "1 Dr Carlton B Goodlett Pl, San Francisco, CA 94102")
    }

    func testWakeUpPhoneIsOptionalAndNormalizesTenDigits() {
        XCTAssertNil(PhoneValidator.validationMessage(""))
        XCTAssertNil(PhoneValidator.normalizedOptionalE164(""))
        XCTAssertEqual(PhoneValidator.normalizedOptionalE164("4155550100"), "+14155550100")
        XCTAssertNotNil(PhoneValidator.validationMessage("123"))
    }

    func testInviteCodeValidationMessages() {
        XCTAssertEqual(InviteCodeValidator.validationMessage(""), "Enter your 6-character family invite code.")
        XCTAssertEqual(InviteCodeValidator.validationMessage("   "), "Enter your 6-character family invite code.")
        XCTAssertEqual(
            InviteCodeValidator.validationMessage("ABC"),
            "Invite codes are 6 characters. Double-check the code from your parent and try again."
        )
        XCTAssertNil(InviteCodeValidator.validationMessage("ab-c12 3"))
        XCTAssertEqual(InviteCodeValidator.normalized("ab-c12 3"), "ABC123")
    }

    func testRestURLKeepsPostgRESTQuerySeparator() {
        let url = APIClient.supabaseURL("rest/v1/family_members?user_id=eq.abc&select=*")
        XCTAssertEqual(url.absoluteString.contains("family_members?user_id=eq.abc"), true)
        XCTAssertFalse(url.absoluteString.contains("%3F"))
    }

    func testLaunchRoutingWaitsForBootstrapBeforeOnboarding() {
        XCTAssertEqual(
            LaunchRouting.destination(isSignedIn: true, demoMode: false, bootstrap: .loading, hasFamily: false, role: .parent),
            .loading
        )
        XCTAssertEqual(
            LaunchRouting.destination(isSignedIn: true, demoMode: false, bootstrap: .idle, hasFamily: false, role: .parent),
            .loading
        )
        XCTAssertEqual(
            LaunchRouting.destination(isSignedIn: true, demoMode: false, bootstrap: .failed("Network unavailable"), hasFamily: false, role: .parent),
            .retry("Network unavailable")
        )
        XCTAssertEqual(
            LaunchRouting.destination(isSignedIn: true, demoMode: false, bootstrap: .loaded, hasFamily: false, role: .parent),
            .onboarding
        )
        XCTAssertEqual(
            LaunchRouting.destination(isSignedIn: true, demoMode: false, bootstrap: .loaded, hasFamily: true, role: .parent),
            .parent
        )
        XCTAssertEqual(
            LaunchRouting.destination(isSignedIn: true, demoMode: true, bootstrap: .idle, hasFamily: true, role: .teen),
            .teen
        )
        XCTAssertEqual(
            LaunchRouting.destination(isSignedIn: false, demoMode: false, bootstrap: .loading, hasFamily: false, role: .parent),
            .auth
        )
    }

    func testDefaultHomePersistenceWithAndWithoutTeens() {
        let primary = UUID()
        let moms = UUID()
        XCTAssertEqual(DefaultHomePersistence.displayedHomeId(teenDefaultId: nil, primaryHomeId: primary), primary)
        XCTAssertEqual(DefaultHomePersistence.displayedHomeId(teenDefaultId: moms, primaryHomeId: primary), moms)
        XCTAssertNil(DefaultHomePersistence.teenDefaultToSave(selectedHomeId: primary, primaryHomeId: primary))
        XCTAssertEqual(DefaultHomePersistence.teenDefaultToSave(selectedHomeId: moms, primaryHomeId: primary), moms)
        XCTAssertEqual(DefaultHomePersistence.primarySwitchOrder(currentPrimaryId: primary, nextPrimaryId: moms), [primary, moms])
        XCTAssertEqual(DefaultHomePersistence.primarySwitchOrder(currentPrimaryId: moms, nextPrimaryId: moms), [])
    }

    func testLiveActivityFeedbackExplainsZeroTeensAndDisabledActivities() {
        XCTAssertEqual(
            LiveActivityFeedback.startBlockReason(teenCount: 0, activitiesEnabled: true),
            "Add a teen first to start a curfew Live Activity."
        )
        XCTAssertEqual(
            LiveActivityFeedback.startBlockReason(teenCount: 1, activitiesEnabled: false),
            "Live Activities are turned off. Enable them for Porchlight in iOS Settings."
        )
        XCTAssertNil(LiveActivityFeedback.startBlockReason(teenCount: 1, activitiesEnabled: true))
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

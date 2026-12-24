import Contacts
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
        address.zip = "9410"
        XCTAssertEqual(address.validationMessage, "Enter a 5-digit ZIP code.")
        address.zip = "00000"
        XCTAssertEqual(address.validationMessage, "Enter a valid 5-digit US ZIP code.")
        address.zip = "94102-1234"
        XCTAssertNil(address.validationMessage)
    }

    func testZipAutofillUsesExactFiveDigitUSCodes() {
        XCTAssertEqual(AddressGeocoder.fiveDigitZip(from: "94102"), "94102")
        XCTAssertEqual(AddressGeocoder.fiveDigitZip(from: "94102-6789"), "94102")
        XCTAssertEqual(AddressGeocoder.fiveDigitZip(from: " ZIP 46601 "), "46601")
        XCTAssertNil(AddressGeocoder.fiveDigitZip(from: "9410"))
        XCTAssertTrue(AddressGeocoder.isValidUSZip("00501"))
        XCTAssertTrue(AddressGeocoder.isValidUSZip("46601"))
        XCTAssertTrue(AddressGeocoder.isValidUSZip("99950"))
        XCTAssertFalse(AddressGeocoder.isValidUSZip("00000"))
        XCTAssertFalse(AddressGeocoder.isValidUSZip("00500"))
        XCTAssertFalse(AddressGeocoder.isValidUSZip("99951"))
        XCTAssertEqual(AddressGeocoder.leadingFivePostalDigits("46601-1234"), "46601")
    }

    func testReverseGeocodePartsBuildEditableStreetAddress() {
        let address = AddressGeocoder.structuredAddress(
            streetNumber: "3466",
            street: "Fox Chase",
            city: "South Bend",
            state: "IN",
            zip: "46614-1234"
        )
        XCTAssertEqual(address?.street, "3466 Fox Chase")
        XCTAssertEqual(address?.city, "South Bend")
        XCTAssertEqual(address?.state, "IN")
        XCTAssertEqual(address?.zip, "46614")
        XCTAssertNil(address?.validationMessage)
        XCTAssertNil(
            AddressGeocoder.structuredAddress(
                streetNumber: nil,
                street: "Fox Chase",
                city: "South Bend",
                state: "IN",
                zip: "46614"
            )
        )
    }

    func testPhoneNumberFormatterNormalizesUSAndE164AndRejectsInvalidInput() {
        XCTAssertEqual(PhoneNumberFormatter.normalizeE164("4155550100"), "+14155550100")
        XCTAssertEqual(PhoneNumberFormatter.normalizeE164("(415) 555-0100"), "+14155550100")
        XCTAssertEqual(PhoneNumberFormatter.normalizeE164("14155550100"), "+14155550100")
        XCTAssertEqual(PhoneNumberFormatter.normalizeE164("+14155550100"), "+14155550100")
        XCTAssertEqual(PhoneNumberFormatter.normalizeE164("+442071838750"), "+442071838750")
        XCTAssertNil(PhoneNumberFormatter.normalizeE164(""))
        XCTAssertNil(PhoneNumberFormatter.normalizeE164("123"))
        XCTAssertNil(PhoneNumberFormatter.normalizeE164("+0123"))
        XCTAssertEqual(PhoneNumberFormatter.validationMessage(""), PhoneNumberFormatter.emptyMessage)
        XCTAssertEqual(PhoneNumberFormatter.validationMessage("123"), PhoneNumberFormatter.invalidMessage)
        XCTAssertNil(PhoneNumberFormatter.validationMessage("4155550100"))
    }

    func testWakeUpContactPrefillAndSaveVersusCancel() {
        XCTAssertEqual(WakeUpContactPrefill.givenName, "Porchlight")
        XCTAssertEqual(WakeUpContactPrefill.familyName, "Wake-Up")
        XCTAssertEqual(WakeUpContactPrefill.displayName, "Porchlight Wake-Up")
        XCTAssertEqual(WakeUpContactPrefill.phoneNumber("  +15555550100  "), "+15555550100")
        XCTAssertTrue(WakeUpContactPrefill.note.contains("Emergency Bypass"))
        XCTAssertTrue(WakeUpContactPrefill.note.contains("Ringtone"))

        let contact = WakeUpContactPrefill.mutableContact(alertNumber: " +15555550100 ")
        XCTAssertEqual(contact.givenName, "Porchlight")
        XCTAssertEqual(contact.familyName, "Wake-Up")
        XCTAssertEqual(contact.organizationName, "Porchlight")
        XCTAssertEqual(contact.phoneNumbers.first?.value.stringValue, "+15555550100")
        XCTAssertEqual(contact.note, WakeUpContactPrefill.note)

        XCTAssertTrue(WakeUpContactPrefill.marksContactSaved(completedWithContact: true))
        XCTAssertFalse(WakeUpContactPrefill.marksContactSaved(completedWithContact: false))
    }

    func testWakeUpReadyRequiresContactBypassAndSavedPhone() {
        XCTAssertFalse(
            WakeUpReadiness.isReady(
                contactExported: true,
                emergencyBypassConfirmed: true,
                phoneE164: ""
            )
        )
        XCTAssertFalse(
            WakeUpReadiness.isReady(
                contactExported: true,
                emergencyBypassConfirmed: true,
                phoneE164: "   "
            )
        )
        XCTAssertTrue(
            WakeUpReadiness.isReady(
                contactExported: true,
                emergencyBypassConfirmed: true,
                phoneE164: "+15555550100"
            )
        )
        XCTAssertFalse(
            WakeUpReadiness.isReady(
                contactExported: false,
                emergencyBypassConfirmed: true,
                phoneE164: "+15555550100"
            )
        )
        XCTAssertFalse(
            WakeUpReadiness.isReady(
                contactExported: true,
                emergencyBypassConfirmed: false,
                phoneE164: "+15555550100"
            )
        )
    }

    func testWakeUpPhoneHydrationAndDualDestinationSaveState() {
        XCTAssertEqual(
            WakeUpPhoneHydration.resolvedPhone(profilePhone: "+14155550100", caregiverPhone: "+14155550999"),
            "+14155550100"
        )
        XCTAssertEqual(
            WakeUpPhoneHydration.resolvedPhone(profilePhone: "  ", caregiverPhone: "+14155550999"),
            "+14155550999"
        )
        XCTAssertEqual(WakeUpPhoneHydration.resolvedPhone(profilePhone: nil, caregiverPhone: nil), "")
        XCTAssertEqual(WakeUpPhoneHydration.destinationCaption(""), "No wake-up phone saved yet")
        XCTAssertEqual(WakeUpPhoneHydration.destinationCaption("+14155550100"), "Calls will dial +14155550100")

        let demoMessage = WakeUpPhoneHydration.demoTestCallMessage(
            destination: "+14155550100",
            alertNumber: "+15555550999"
        )
        XCTAssertEqual(
            demoMessage,
            "Demo Mode: a test wake-up call would dial +14155550100 from +15555550999. On a real phone, confirm it breaks through Silent Mode."
        )
        XCTAssertTrue(demoMessage.contains("dial +14155550100 from +15555550999"))
        XCTAssertFalse(demoMessage.contains("dial +15555550999 from +14155550100"))
        XCTAssertEqual(
            WakeUpPhoneHydration.demoTestCallMessage(destination: "  ", alertNumber: "+15555550999"),
            "Save a wake-up phone before sending a test call."
        )

        XCTAssertEqual(WakeUpPhoneSaveResult.rpcName, "set_own_wakeup_phone")
        XCTAssertEqual(
            WakeUpPhoneSaveResult.rpcBody(normalizedPhone: "+14155550100"),
            ["p_phone_e164": "+14155550100"]
        )
        XCTAssertEqual(
            APIClient.supabaseURL("rest/v1/rpc/\(WakeUpPhoneSaveResult.rpcName)").absoluteString.contains("rpc/set_own_wakeup_phone"),
            true
        )

        let saved = WakeUpPhoneSaveResult.outcome(normalizedPhone: "+14155550100", rpcError: nil)
        XCTAssertTrue(saved.didSave)
        XCTAssertEqual(saved.message, "Wake-up phone saved. Calls will dial +14155550100.")

        let failed = WakeUpPhoneSaveResult.outcome(
            normalizedPhone: "+14155550100",
            rpcError: "Only a parent can save a wake-up phone"
        )
        XCTAssertFalse(failed.didSave)
        XCTAssertEqual(failed.message, "Only a parent can save a wake-up phone")
    }

    func testTeenExtensionRequestFeedbackAndDuplicateGuard() {
        XCTAssertTrue(ExtensionRequestFeedback.canRequest(isSending: false, hasPending: false))
        XCTAssertFalse(ExtensionRequestFeedback.canRequest(isSending: true, hasPending: false))
        XCTAssertFalse(ExtensionRequestFeedback.canRequest(isSending: false, hasPending: true))
        XCTAssertEqual(ExtensionRequestFeedback.buttonTitle(isSending: true, hasPending: false), "Sending…")
        XCTAssertEqual(ExtensionRequestFeedback.buttonTitle(isSending: false, hasPending: true), "Waiting for parent")
        XCTAssertEqual(
            ExtensionRequestFeedback.statusMessage(isSending: false, hasPending: true, error: nil),
            "Requested +15 min — waiting for parent"
        )
        XCTAssertEqual(
            ExtensionRequestFeedback.statusMessage(isSending: false, hasPending: false, error: "Only a teen can request an extension"),
            "Only a teen can request an extension"
        )
        XCTAssertEqual(
            ExtensionRequestFeedback.statusMessage(isSending: true, hasPending: false, error: nil),
            "Sending request…"
        )
    }

    func testWakeUpPhoneIsOptionalAndNormalizesTenDigits() {
        XCTAssertNil(PhoneValidator.validationMessage(""))
        XCTAssertNil(PhoneValidator.normalizedOptionalE164(""))
        XCTAssertEqual(PhoneValidator.normalizedOptionalE164("4155550100"), "+14155550100")
        XCTAssertEqual(PhoneValidator.normalizedOptionalE164("574-555-1234"), "+15745551234")
        XCTAssertEqual(PhoneValidator.normalizedOptionalE164("(574) 555-1234"), "+15745551234")
        XCTAssertEqual(PhoneValidator.normalizedOptionalE164("15745551234"), "+15745551234")
        XCTAssertEqual(PhoneValidator.normalizedOptionalE164("+15745551234"), "+15745551234")
        XCTAssertNil(PhoneValidator.validationMessage("574-555-1234"))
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

    func testIndianapolisCurfewInstantMatchesWallClockInWinterAndSummer() {
        let zone = TimeZone(identifier: "America/Indianapolis")!
        let winter = CurfewEngine.curfewDate(nightDate: "2026-12-24", clock: "22:00", timeZone: zone, extraMinutes: 0)
        let summer = CurfewEngine.curfewDate(nightDate: "2026-07-15", clock: "22:00", timeZone: zone, extraMinutes: 0)
        XCTAssertEqual(iso(winter), "2026-12-25T03:00:00Z")
        XCTAssertEqual(iso(summer), "2026-07-16T02:00:00Z")
    }

    func testCurfewDeadlineUsesFamilyTimezoneWhenDeviceTimezoneDiffers() {
        let family = TimeZone(identifier: "America/Indianapolis")!
        let device = TimeZone(identifier: "America/Los_Angeles")!
        let deadline = CurfewEngine.curfewDate(nightDate: "2026-12-24", clock: "22:00", timeZone: family, extraMinutes: 0)
        XCTAssertEqual(iso(deadline), "2026-12-25T03:00:00Z")
        XCTAssertEqual(
            CurfewEngine.displayTime(deadline, familyTimeZone: family, deviceTimeZone: family),
            "10:00 PM"
        )
        let travelingLabel = CurfewEngine.displayTime(deadline, familyTimeZone: family, deviceTimeZone: device)
        XCTAssertTrue(travelingLabel.hasPrefix("10:00 PM"))
        XCTAssertNotEqual(travelingLabel, "10:00 PM")
        XCTAssertFalse(travelingLabel.contains("7:00 PM"))
        let pacificLabel = CurfewEngine.displayTime(deadline, familyTimeZone: device, deviceTimeZone: device)
        XCTAssertEqual(pacificLabel, "7:00 PM")
    }

    func testDisplayedCurfewAndCountdownAgreeAtElevenTwentyNineIndianapolis() {
        let family = TimeZone(identifier: "America/Indianapolis")!
        let deadline = CurfewEngine.curfewDate(nightDate: "2026-12-24", clock: "22:00", timeZone: family, extraMinutes: 0)
        let now = isoDate("2026-12-24T16:29:00Z")
        XCTAssertEqual(CurfewEngine.displayTime(deadline, familyTimeZone: family, deviceTimeZone: family), "10:00 PM")
        XCTAssertEqual(CurfewEngine.countdownText(until: deadline, now: now), "10h 31m")
        XCTAssertEqual(deadline.timeIntervalSince(now), 10 * 3600 + 31 * 60)
    }

    func testDSTSpringForwardAndFallBackKeepTenPmWallClock() {
        let zone = TimeZone(identifier: "America/New_York")!
        let spring = CurfewEngine.curfewDate(nightDate: "2026-03-08", clock: "22:00", timeZone: zone, extraMinutes: 0)
        let fall = CurfewEngine.curfewDate(nightDate: "2026-11-01", clock: "22:00", timeZone: zone, extraMinutes: 0)
        XCTAssertEqual(iso(spring), "2026-03-09T02:00:00Z")
        XCTAssertEqual(iso(fall), "2026-11-02T03:00:00Z")
        XCTAssertEqual(CurfewEngine.displayTime(spring, familyTimeZone: zone, deviceTimeZone: zone), "10:00 PM")
        XCTAssertEqual(CurfewEngine.displayTime(fall, familyTimeZone: zone, deviceTimeZone: zone), "10:00 PM")
    }

    func testMidnightCurfewBelongsToTheNextMorningAndDoesNotFlashRawClock() {
        let zone = TimeZone(identifier: "America/Indianapolis")!
        let midnight = CurfewEngine.curfewDate(nightDate: "2026-12-23", clock: "00:30", timeZone: zone, extraMinutes: 0)
        let evening = CurfewEngine.curfewDate(nightDate: "2026-12-23", clock: "22:00", timeZone: zone, extraMinutes: 0)
        XCTAssertEqual(iso(midnight), "2026-12-24T05:30:00Z")
        XCTAssertEqual(iso(evening), "2026-12-24T03:00:00Z")
        let label = CurfewEngine.displayClock("22:00", nightDate: "2026-12-23", familyTimeZone: zone, deviceTimeZone: zone)
        XCTAssertEqual(label, "10:00 PM")
        XCTAssertNotEqual(label, "22:00")
    }

    func testPhoenixAndUTCCurfewsDoNotShiftWithDST() {
        let phoenix = TimeZone(identifier: "America/Phoenix")!
        let utc = TimeZone(identifier: "UTC")!
        XCTAssertEqual(
            iso(CurfewEngine.curfewDate(nightDate: "2026-07-15", clock: "22:00", timeZone: phoenix, extraMinutes: 0)),
            "2026-07-16T05:00:00Z"
        )
        XCTAssertEqual(
            iso(CurfewEngine.curfewDate(nightDate: "2026-12-24", clock: "22:00", timeZone: utc, extraMinutes: 0)),
            "2026-12-24T22:00:00Z"
        )
    }

    func testParentRefreshDebouncesUnlessForced() {
        let now = Date()
        XCTAssertTrue(ParentRefreshPolicy.shouldRefresh(lastRefresh: nil, now: now, force: false))
        XCTAssertFalse(ParentRefreshPolicy.shouldRefresh(lastRefresh: now, now: now.addingTimeInterval(1), force: false))
        XCTAssertTrue(ParentRefreshPolicy.shouldRefresh(lastRefresh: now, now: now.addingTimeInterval(1), force: true))
        XCTAssertTrue(ParentRefreshPolicy.shouldRefresh(lastRefresh: now, now: now.addingTimeInterval(2), force: false))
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

    private func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    private func isoDate(_ value: String) -> Date {
        ISO8601DateFormatter().date(from: value) ?? Date.distantPast
    }
}

import CoreLocation
import Foundation

struct ResolvedStreetAddress {
    var formattedAddress: String
    var coordinate: Coordinate
}

struct StructuredAddress: Equatable {
    var street = ""
    var city = ""
    var state = ""
    var zip = ""

    var trimmedStreet: String { street.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedCity: String { city.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedState: String { state.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedZip: String { zip.trimmingCharacters(in: .whitespacesAndNewlines) }

    var composed: String {
        "\(trimmedStreet), \(trimmedCity), \(trimmedState) \(trimmedZip)"
    }

    var validationMessage: String? {
        if trimmedStreet.isEmpty || trimmedCity.isEmpty || trimmedState.isEmpty || trimmedZip.isEmpty {
            return "Enter street address, city, state, and ZIP."
        }
        if !AddressGeocoder.looksLikeStreetAddress(trimmedStreet) {
            return AddressGeocoder.failureMessage
        }
        guard let zip = AddressGeocoder.fiveDigitZip(from: trimmedZip) else {
            return "Enter a 5-digit ZIP code."
        }
        if !AddressGeocoder.isValidUSZip(zip) {
            return "Enter a valid 5-digit US ZIP code."
        }
        return nil
    }
}

enum PhoneValidator {
    static func normalizedOptionalE164(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        let digits = trimmed.filter(\.isNumber)
        if trimmed.hasPrefix("+"), digits.count >= 8, digits.count <= 15 {
            return "+\(digits)"
        }
        if digits.count == 10 {
            return "+1\(digits)"
        }
        if digits.count == 11, digits.hasPrefix("1") {
            return "+\(digits)"
        }
        return nil
    }

    static func validationMessage(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        if normalizedOptionalE164(trimmed) == nil {
            return "Enter a 10-digit US phone number, or leave wake-up phone blank."
        }
        return nil
    }
}

enum InviteCodeValidator {
    static func normalized(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
    }

    static func validationMessage(_ raw: String) -> String? {
        let code = normalized(raw)
        if code.isEmpty {
            return "Enter your 6-character family invite code."
        }
        let isSixAlphanumeric = code.count == 6 && code.allSatisfy { $0.isLetter || $0.isNumber }
        if !isSixAlphanumeric {
            return "Invite codes are 6 characters. Double-check the code from your parent and try again."
        }
        return nil
    }
}

enum AddressGeocoder {
    static let failureMessage = "Couldn't find that street address. Enter a full street address, city, and state (for example, 123 Main St, South Bend, IN)."

    static func resolve(_ address: StructuredAddress) async throws -> ResolvedStreetAddress {
        if let message = address.validationMessage {
            throw APIError.message(message)
        }
        return try await resolve(address.composed)
    }

    static func looksLikeStreetAddress(_ address: String) -> Bool {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.rangeOfCharacter(from: .decimalDigits) != nil else { return false }
        let words = trimmed
            .split { $0.isWhitespace || $0 == "," }
            .filter { !$0.isEmpty }
        return words.count >= 2
    }

    static func resolve(_ address: String) async throws -> ResolvedStreetAddress {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard looksLikeStreetAddress(trimmed) else {
            throw APIError.message(failureMessage)
        }
        let placemarks: [CLPlacemark]
        do {
            placemarks = try await CLGeocoder().geocodeAddressString(trimmed)
        } catch {
            throw APIError.message(failureMessage)
        }
        guard let placemark = placemarks.first,
              isStreetLevel(placemark),
              let location = placemark.location
        else {
            throw APIError.message(failureMessage)
        }
        return ResolvedStreetAddress(
            formattedAddress: formattedAddress(from: placemark, fallback: trimmed),
            coordinate: Coordinate(lat: location.coordinate.latitude, lng: location.coordinate.longitude)
        )
    }

    static func coordinate(for address: String) async throws -> Coordinate {
        try await resolve(address).coordinate
    }

    /// First run of five consecutive digits in a ZIP field, including ZIP+4.
    static func fiveDigitZip(from raw: String) -> String? {
        guard let range = raw.range(of: #"\d{5}"#, options: .regularExpression) else { return nil }
        return String(raw[range])
    }

    /// US ZIP codes run from 00501 through 99950.
    static func isValidUSZip(_ zip: String) -> Bool {
        guard zip.count == 5, zip.allSatisfy(\.isNumber), let value = Int(zip) else { return false }
        return (501...99950).contains(value)
    }

    static func leadingFivePostalDigits(_ postalCode: String?) -> String? {
        let digits = (postalCode ?? "").filter(\.isNumber)
        guard digits.count >= 5 else { return nil }
        return String(digits.prefix(5))
    }

    enum ZipPlaceLookup {
        case found(city: String, state: String)
        case rejected
        case failed
    }

    /// City and state only when a returned placemark is in the US and its postal code matches `zip`.
    static func cityState(forZip zip: String) async -> ZipPlaceLookup {
        guard isValidUSZip(zip) else { return .rejected }
        let placemarks: [CLPlacemark]
        do {
            placemarks = try await CLGeocoder().geocodeAddressString("\(zip), USA")
        } catch {
            return .failed
        }
        guard let placemark = placemarks.first(where: { exactUSZipMatch($0, zip: zip) }) else {
            return .rejected
        }
        let city = trimmed(placemark.locality)
        let state = trimmed(placemark.administrativeArea)
        if city.isEmpty && state.isEmpty { return .rejected }
        return .found(city: city, state: state)
    }

    private static func exactUSZipMatch(_ placemark: CLPlacemark, zip: String) -> Bool {
        let country = placemark.isoCountryCode?.uppercased() ?? ""
        guard country == "US" || country == "USA" else { return false }
        return leadingFivePostalDigits(placemark.postalCode) == zip
    }

    static func isStreetLevel(_ placemark: CLPlacemark) -> Bool {
        guard let location = placemark.location,
              CLLocationCoordinate2DIsValid(location.coordinate)
        else {
            return false
        }
        let street = trimmed(placemark.thoroughfare)
        guard !street.isEmpty else { return false }
        let number = trimmed(placemark.subThoroughfare)
        let city = trimmed(placemark.locality)
        let zip = trimmed(placemark.postalCode)
        return !number.isEmpty || !city.isEmpty || !zip.isEmpty
    }

    /// Builds editable Street / City / State / ZIP fields from reverse-geocode parts.
    static func structuredAddress(
        streetNumber: String?,
        street: String?,
        city: String?,
        state: String?,
        zip: String?
    ) -> StructuredAddress? {
        let line = [trimmed(streetNumber), trimmed(street)].filter { !$0.isEmpty }.joined(separator: " ")
        let cityName = trimmed(city)
        let stateName = trimmed(state)
        let postal = leadingFivePostalDigits(zip) ?? trimmed(zip)
        guard !line.isEmpty, looksLikeStreetAddress(line), !cityName.isEmpty, !stateName.isEmpty, isValidUSZip(postal) else {
            return nil
        }
        return StructuredAddress(street: line, city: cityName, state: stateName, zip: postal)
    }

    static func structuredAddress(from placemark: CLPlacemark) -> StructuredAddress? {
        structuredAddress(
            streetNumber: placemark.subThoroughfare,
            street: placemark.thoroughfare,
            city: placemark.locality,
            state: placemark.administrativeArea,
            zip: placemark.postalCode
        )
    }

    static func reverseGeocode(_ location: CLLocation) async throws -> StructuredAddress {
        let placemarks: [CLPlacemark]
        do {
            placemarks = try await CLGeocoder().reverseGeocodeLocation(location)
        } catch {
            throw APIError.message("Couldn't read the street address for your current location. Enter the address instead.")
        }
        guard let address = placemarks.compactMap(structuredAddress(from:)).first else {
            throw APIError.message("Couldn't read a street address for your current location. Enter the address instead.")
        }
        return address
    }

    static func formattedAddress(from placemark: CLPlacemark, fallback: String) -> String {
        let street = [trimmed(placemark.subThoroughfare), trimmed(placemark.thoroughfare)]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let city = trimmed(placemark.locality)
        let state = trimmed(placemark.administrativeArea)
        let zip = trimmed(placemark.postalCode)
        let region = [city, state].filter { !$0.isEmpty }.joined(separator: ", ")
        let localityLine = [region, zip].filter { !$0.isEmpty }.joined(separator: " ")
        let formatted = [street, localityLine].filter { !$0.isEmpty }.joined(separator: ", ")
        return formatted.isEmpty ? fallback : formatted
    }

    private static func trimmed(_ value: String?) -> String {
        (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum AuthFormValidator {
    static let minimumPasswordLength = 6

    static func message(email: String, password: String, isSignUp: Bool) -> String? {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPassword = password.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedEmail.isEmpty && trimmedPassword.isEmpty {
            return "Enter your email and password."
        }
        if trimmedEmail.isEmpty {
            return "Enter your email address."
        }
        if !looksLikeEmail(trimmedEmail) {
            return "Enter a valid email address."
        }
        if trimmedPassword.isEmpty {
            return "Enter your password."
        }
        if isSignUp && trimmedPassword.count < minimumPasswordLength {
            return "Password must be at least \(minimumPasswordLength) characters."
        }
        return nil
    }

    static func looksLikeEmail(_ email: String) -> Bool {
        guard !email.contains(where: \.isWhitespace) else { return false }
        guard let at = email.firstIndex(of: "@") else { return false }
        let domain = email[email.index(after: at)...]
        guard let dot = domain.firstIndex(of: ".") else { return false }
        return dot != domain.startIndex && domain.index(after: dot) != domain.endIndex
    }
}

@MainActor
final class CurrentLocationReader: NSObject, CLLocationManagerDelegate {
    static let shared = CurrentLocationReader()

    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocation, Error>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
    }

    func currentLocation() async throws -> CLLocation {
        if continuation != nil {
            throw APIError.message("Porchlight is already looking up your location.")
        }
        switch manager.authorizationStatus {
        case .denied, .restricted:
            throw APIError.message("Location is off for Porchlight. Enter the street address, or turn on Location in Settings.")
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            break
        @unknown default:
            break
        }
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            if Self.isAuthorized(self.manager.authorizationStatus) {
                self.manager.requestLocation()
            }
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard continuation != nil else { return }
        switch manager.authorizationStatus {
        case .denied, .restricted:
            finish(.failure(APIError.message("Location is off for Porchlight. Enter the street address, or turn on Location in Settings.")))
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        default:
            break
        }
    }

    private static func isAuthorized(_ status: CLAuthorizationStatus) -> Bool {
        status == .authorizedWhenInUse || status == .authorizedAlways
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        finish(.success(location))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finish(.failure(APIError.message("Couldn't read your current location. Enter the street address instead.")))
    }

    private func finish(_ result: Result<CLLocation, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(with: result)
    }
}

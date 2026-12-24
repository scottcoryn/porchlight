import CoreLocation
import Foundation

enum AddressGeocoder {
    static let failureMessage = "Couldn't find that address. Enter a full street address, city, and state."

    static func coordinate(for address: String) async throws -> Coordinate {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw APIError.message(failureMessage)
        }
        let placemarks: [CLPlacemark]
        do {
            placemarks = try await CLGeocoder().geocodeAddressString(trimmed)
        } catch {
            throw APIError.message(failureMessage)
        }
        guard let placemark = placemarks.first,
              let location = placemark.location,
              CLLocationCoordinate2DIsValid(location.coordinate),
              hasRealPlace(placemark)
        else {
            throw APIError.message(failureMessage)
        }
        return Coordinate(lat: location.coordinate.latitude, lng: location.coordinate.longitude)
    }

    private static func hasRealPlace(_ placemark: CLPlacemark) -> Bool {
        let parts = [
            placemark.thoroughfare,
            placemark.subThoroughfare,
            placemark.locality,
            placemark.subLocality,
            placemark.administrativeArea,
            placemark.postalCode,
            placemark.name
        ]
        return parts.contains { value in
            !(value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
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

import Foundation

enum PhoneNumberFormatter {
    static let emptyMessage = "Enter a wake-up phone number."
    static let invalidMessage = "Enter a 10-digit US number, or a valid international number starting with +."

    /// Accepts a US 10-digit number, 11-digit `1XXXXXXXXXX`, or E.164 `+[1-9]` plus 7 to 14 more digits.
    static func normalizeE164(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let digits = trimmed.filter(\.isNumber)
        if trimmed.hasPrefix("+") {
            guard digits.range(of: #"^[1-9]\d{7,14}$"#, options: .regularExpression) != nil else {
                return nil
            }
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
        if trimmed.isEmpty { return emptyMessage }
        if normalizeE164(trimmed) == nil { return invalidMessage }
        return nil
    }
}

enum WakeUpPhoneHydration {
    /// Prefer the signed-in profile phone, then the matching caregiver row.
    static func resolvedPhone(profilePhone: String?, caregiverPhone: String?) -> String {
        let profile = profilePhone?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !profile.isEmpty { return profile }
        let caregiver = caregiverPhone?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return caregiver
    }

    static func destinationCaption(_ phone: String) -> String {
        let trimmed = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "No wake-up phone saved yet" }
        return "Calls will dial \(trimmed)"
    }
}

enum WakeUpPhoneSaveResult: Equatable {
    case saved(String)
    case failed(String)

    var message: String {
        switch self {
        case .saved(let phone):
            return "Wake-up phone saved. Calls will dial \(phone)."
        case .failed(let message):
            return message
        }
    }

    var didSave: Bool {
        if case .saved = self { return true }
        return false
    }

    /// A save counts only when both the profile and caregiver writes succeed.
    static func outcome(
        normalizedPhone: String,
        profileError: String?,
        caregiverError: String?
    ) -> WakeUpPhoneSaveResult {
        if let profileError, !profileError.isEmpty {
            return .failed(profileError)
        }
        if let caregiverError, !caregiverError.isEmpty {
            return .failed(caregiverError)
        }
        return .saved(normalizedPhone)
    }
}

enum ExtensionRequestFeedback {
    static let pendingMessage = "Requested +15 min — waiting for parent"
    static let sendingMessage = "Sending request…"

    static func canRequest(isSending: Bool, hasPending: Bool) -> Bool {
        !isSending && !hasPending
    }

    static func buttonTitle(isSending: Bool, hasPending: Bool) -> String {
        if isSending { return "Sending…" }
        if hasPending { return "Waiting for parent" }
        return "Ask for 15 min"
    }

    static func statusMessage(isSending: Bool, hasPending: Bool, error: String?) -> String? {
        if let error, !error.isEmpty { return error }
        if isSending { return sendingMessage }
        if hasPending { return pendingMessage }
        return nil
    }
}

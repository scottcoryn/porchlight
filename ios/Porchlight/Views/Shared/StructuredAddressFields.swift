import SwiftUI

struct StructuredAddressFields: View {
    @Binding var address: StructuredAddress
    @State private var lookupTask: Task<Void, Never>?
    @State private var lookupID = 0
    @State private var lookingUpZip = false
    @State private var locating = false
    @State private var locationError: String?
    @State private var lastAutofilledCity = ""
    @State private var lastAutofilledState = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            labeledField("Street address") {
                TextField("Street address", text: $address.street)
                    .textInputAutocapitalization(.words)
                    .textContentType(.streetAddressLine1)
                    .twilightGlassField()
            }
            labeledField("ZIP") {
                TextField("5-digit ZIP", text: $address.zip)
                    .keyboardType(.numbersAndPunctuation)
                    .textContentType(.postalCode)
                    .twilightGlassField()
                    .overlay(alignment: .trailing) {
                        if lookingUpZip {
                            ProgressView()
                                .controlSize(.mini)
                                .tint(Theme.accentAmber)
                                .padding(.trailing, 12)
                                .accessibilityLabel("Looking up ZIP code")
                        }
                    }
            }
            HStack(alignment: .top, spacing: 12) {
                labeledField("City") {
                    TextField("City", text: $address.city)
                        .textInputAutocapitalization(.words)
                        .textContentType(.addressCity)
                        .twilightGlassField()
                }
                labeledField("State") {
                    TextField("State", text: $address.state)
                        .textInputAutocapitalization(.characters)
                        .textContentType(.addressState)
                        .twilightGlassField()
                }
            }
            Button {
                Task { await fillFromCurrentLocation() }
            } label: {
                HStack(spacing: 8) {
                    if locating {
                        ProgressView()
                            .controlSize(.small)
                            .tint(Theme.accentAmber)
                    }
                    Text(locating ? "Finding your address…" : "Use current location")
                        .font(Theme.bodyFont)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(PorchButtonStyle(filled: false))
            .disabled(locating)
            if let locationError {
                Text(locationError)
                    .font(Theme.captionFont)
                    .foregroundStyle(Theme.statusAlert)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear {
            scheduleZipLookup(address.zip)
        }
        .onChange(of: address.zip) { _, newValue in
            scheduleZipLookup(newValue)
        }
        .onDisappear {
            lookupTask?.cancel()
            lookingUpZip = false
        }
    }

    private func labeledField<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(Theme.captionFont)
                .foregroundStyle(Theme.textSecondary)
            content()
        }
    }

    private func fillFromCurrentLocation() async {
        locationError = nil
        locating = true
        defer { locating = false }
        do {
            let location = try await CurrentLocationReader.shared.currentLocation()
            address = try await AddressGeocoder.reverseGeocode(location)
        } catch {
            locationError = error.localizedDescription
        }
    }

    private func scheduleZipLookup(_ raw: String) {
        lookupTask?.cancel()
        guard let zip = AddressGeocoder.fiveDigitZip(from: raw) else {
            lookingUpZip = false
            return
        }
        lookupID += 1
        let id = lookupID
        if !AddressGeocoder.isValidUSZip(zip) {
            lookingUpZip = false
            clearStaleAutofill()
            return
        }
        lookingUpZip = true
        lookupTask = Task {
            try? await Task.sleep(nanoseconds: 280_000_000)
            guard !Task.isCancelled, id == lookupID else { return }
            let result = await AddressGeocoder.cityState(forZip: zip)
            guard !Task.isCancelled, id == lookupID else { return }
            guard AddressGeocoder.fiveDigitZip(from: address.zip) == zip else { return }
            lookingUpZip = false
            switch result {
            case .found(let city, let state):
                applyAutofill(city: city, state: state)
            case .rejected:
                clearStaleAutofill()
            case .failed:
                break
            }
        }
    }

    private func applyAutofill(city: String, state: String) {
        if !city.isEmpty, shouldReplace(address.city, lastAutofill: lastAutofilledCity) {
            address.city = city
            lastAutofilledCity = city
        }
        if !state.isEmpty, shouldReplace(address.state, lastAutofill: lastAutofilledState) {
            address.state = state
            lastAutofilledState = state
        }
    }

    private func clearStaleAutofill() {
        if matchesLastAutofill(address.city, lastAutofill: lastAutofilledCity) {
            address.city = ""
            lastAutofilledCity = ""
        }
        if matchesLastAutofill(address.state, lastAutofill: lastAutofilledState) {
            address.state = ""
            lastAutofilledState = ""
        }
    }

    private func shouldReplace(_ current: String, lastAutofill: String) -> Bool {
        let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        return matchesLastAutofill(current, lastAutofill: lastAutofill)
    }

    private func matchesLastAutofill(_ current: String, lastAutofill: String) -> Bool {
        let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !lastAutofill.isEmpty else { return false }
        return trimmed.caseInsensitiveCompare(lastAutofill) == .orderedSame
    }
}

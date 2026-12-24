import SwiftUI

struct OnboardingFlowView: View {
    @EnvironmentObject private var model: AppModel
    @State private var role: FamilyRole = .parent
    @State private var creating = true
    @State private var familyName = "Our family"
    @State private var homeAddress = StructuredAddress()
    @State private var radius = 150.0
    @State private var inviteCode = ""
    @State private var phone = ""
    @State private var busy = false
    @State private var lookingUpAddress = false
    @State private var setupError: String?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    WelcomeHero(height: 190)
                    VStack(alignment: .leading, spacing: 22) {
                        Text("Set up Porchlight")
                            .font(Theme.titleFont)
                            .foregroundStyle(Theme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Create a family or join with an invite code. Home is geocoded from the street address.")
                            .font(Theme.bodyFont)
                            .foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)

                        setupForm

                        if let setupError = setupError ?? model.errorMessage {
                            Text(setupError)
                                .font(Theme.bodyFont)
                                .foregroundStyle(Theme.statusAlert)
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Theme.statusAlert.opacity(0.16), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(Theme.statusAlert.opacity(0.55), lineWidth: 1)
                                )
                                .id("setup-error")
                        }

                        Button(buttonTitle) {
                            Task { await submit(proxy: proxy) }
                        }
                        .buttonStyle(PorchButtonStyle())
                        .disabled(busy)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 28)
                    .padding(.bottom, 36)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .clipped()
        .ignoresSafeArea(edges: .top)
        .background(TwilightBackground())
        .preferredColorScheme(.dark)
        .task {
            await model.refreshBootstrap()
        }
        .onChange(of: role) { _, _ in clearSetupError() }
        .onChange(of: creating) { _, _ in clearSetupError() }
        .onChange(of: familyName) { _, _ in clearSetupError() }
        .onChange(of: homeAddress) { _, _ in clearSetupError() }
        .onChange(of: phone) { _, _ in clearSetupError() }
        .onChange(of: inviteCode) { _, _ in clearSetupError() }
        .onChange(of: radius) { _, _ in clearSetupError() }
    }

    private func clearSetupError() {
        setupError = nil
        model.errorMessage = nil
    }

    private var buttonTitle: String {
        if lookingUpAddress { return "Looking up address…" }
        if busy { return role == .parent && creating ? "Creating family…" : "Joining family…" }
        return role == .parent && creating ? "Create family" : "Join family"
    }

    private var setupForm: some View {
        VStack(alignment: .leading, spacing: 16) {
            GlassSection(title: "Who is using this phone?") {
                Picker("Role", selection: $role) {
                    ForEach(FamilyRole.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
            }

            if role == .parent {
                Picker("Setup", selection: $creating) {
                    Text("Create a family").tag(true)
                    Text("Join with a code").tag(false)
                }
                .pickerStyle(.segmented)
            }

            if role == .parent && creating {
                GlassSection(title: "Family") {
                    TextField("Family name", text: $familyName)
                        .twilightGlassField()
                    StructuredAddressFields(address: $homeAddress)
                    Stepper("Geofence radius: \(Int(radius)) m", value: $radius, in: 50...500, step: 10)
                        .foregroundStyle(Theme.textPrimary)
                    TextField("Wake-up phone (optional)", text: $phone)
                        .keyboardType(.phonePad)
                        .twilightGlassField()
                }
            } else {
                GlassSection(title: "Join") {
                    TextField("6-character invite code", text: $inviteCode)
                        .textInputAutocapitalization(.characters)
                        .twilightGlassField()
                    if role == .parent {
                        TextField("Wake-up phone (optional)", text: $phone)
                            .keyboardType(.phonePad)
                            .twilightGlassField()
                    }
                }
            }
        }
    }

    private func submit(proxy: ScrollViewProxy) async {
        setupError = nil
        model.errorMessage = nil

        if role == .parent && creating {
            if familyName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                showError("Enter a family name.", proxy: proxy)
                return
            }
            if let message = homeAddress.validationMessage {
                showError(message, proxy: proxy)
                return
            }
        } else if let message = InviteCodeValidator.validationMessage(inviteCode) {
            showError(message, proxy: proxy)
            return
        }

        if role == .parent, let message = PhoneValidator.validationMessage(phone) {
            showError(message, proxy: proxy)
            return
        }

        busy = true
        defer {
            busy = false
            lookingUpAddress = false
        }

        do {
            let normalizedPhone = role == .parent ? PhoneValidator.normalizedOptionalE164(phone) : nil
            if role == .parent && creating {
                lookingUpAddress = true
                let resolved = try await AddressGeocoder.resolve(homeAddress)
                lookingUpAddress = false
                try await model.createFamily(
                    name: familyName.trimmingCharacters(in: .whitespacesAndNewlines),
                    address: resolved.formattedAddress,
                    coordinate: resolved.coordinate,
                    radiusM: Int(radius),
                    phoneE164: normalizedPhone
                )
            } else {
                try await model.joinFamily(
                    inviteCode: InviteCodeValidator.normalized(inviteCode),
                    role: role,
                    phoneE164: normalizedPhone
                )
            }
            if model.activeFamily == nil {
                showError(model.errorMessage ?? "Porchlight could not open Tonight after setup. Try again.", proxy: proxy)
            }
        } catch {
            lookingUpAddress = false
            showError(error.localizedDescription, proxy: proxy)
        }
    }

    private func showError(_ message: String, proxy: ScrollViewProxy) {
        setupError = message
        model.errorMessage = message
        DispatchQueue.main.async {
            withAnimation {
                proxy.scrollTo("setup-error", anchor: .center)
            }
        }
    }
}

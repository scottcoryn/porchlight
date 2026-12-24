import SwiftUI
import UIKit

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
    @FocusState private var focusedField: SetupField?

    private enum SetupField: Hashable {
        case familyName, phone, invite
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        setupHeader
                        VStack(alignment: .leading, spacing: 22) {
                            Text("Create a family or join with an invite code. Home is looked up from the street address.")
                                .font(Theme.bodyFont)
                                .foregroundStyle(Theme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)

                            setupForm
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 8)
                        .padding(.bottom, 24)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollDismissesKeyboard(.interactively)
                .safeAreaInset(edge: .bottom) {
                    setupFooter(proxy: proxy)
                }
            }
            .background(TwilightBackground())
            .toolbar(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { dismissKeyboard() }
                }
            }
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
        .preferredColorScheme(.dark)
    }

    private var setupHeader: some View {
        VStack(spacing: 20) {
            Image("PorchlightHero")
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity)
                .frame(maxHeight: 168)
                .padding(.horizontal, 16)
                .accessibilityHidden(true)
            Text("Set up Porchlight")
                .font(Theme.titleFont)
                .foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
        }
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    private func setupFooter(proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 12) {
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

            Button {
                dismissKeyboard()
                Task { await submit(proxy: proxy) }
            } label: {
                HStack(spacing: 10) {
                    if busy || lookingUpAddress {
                        ProgressView()
                            .tint(Theme.onAccent)
                    }
                    Text(buttonTitle)
                }
            }
            .buttonStyle(PorchButtonStyle())
            .disabled(busy || lookingUpAddress)
            .accessibilityIdentifier("setup-primary-cta")
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 12)
        .background(Theme.bgCanvas.opacity(0.96))
    }

    private func dismissKeyboard() {
        focusedField = nil
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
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
                    labeledField("Family name") {
                        TextField("Family name", text: $familyName)
                            .focused($focusedField, equals: .familyName)
                            .twilightGlassField()
                    }
                    StructuredAddressFields(address: $homeAddress)
                    labeledField("Home geofence") {
                        Stepper("Geofence radius: \(Int(radius)) m", value: $radius, in: 50...500, step: 10)
                            .foregroundStyle(Theme.textPrimary)
                    }
                    labeledField("Wake-up phone (optional)") {
                        TextField("10-digit US number", text: $phone)
                            .keyboardType(.phonePad)
                            .textContentType(.telephoneNumber)
                            .focused($focusedField, equals: .phone)
                            .twilightGlassField()
                    }
                }
            } else {
                GlassSection(title: "Join") {
                    labeledField("Invite code") {
                        TextField("6-character invite code", text: $inviteCode)
                            .textInputAutocapitalization(.characters)
                            .focused($focusedField, equals: .invite)
                            .twilightGlassField()
                    }
                    if role == .parent {
                        labeledField("Wake-up phone (optional)") {
                            TextField("10-digit US number", text: $phone)
                                .keyboardType(.phonePad)
                                .textContentType(.telephoneNumber)
                                .focused($focusedField, equals: .phone)
                                .twilightGlassField()
                        }
                    }
                }
            }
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
            showError(friendlySetupError(error), proxy: proxy)
        }
    }

    private func friendlySetupError(_ error: Error) -> String {
        let message = error.localizedDescription
        if message.localizedCaseInsensitiveContains("already in a family") {
            return "This account already has a family. Reopen Porchlight to load Tonight."
        }
        if message.localizedCaseInsensitiveContains("profile not found")
            || message.localizedCaseInsensitiveContains("profile is missing") {
            return "Your account profile is missing. Sign out, sign back in, and try again."
        }
        if message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || message == "Request failed" {
            return "Porchlight could not create the family. Check the address and try again."
        }
        return message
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

import SwiftUI

struct OnboardingFlowView: View {
    @EnvironmentObject private var model: AppModel
    @State private var role: FamilyRole = .parent
    @State private var creating = true
    @State private var familyName = "Our family"
    @State private var homeAddress = ""
    @State private var homeLat = "37.7749"
    @State private var homeLng = "-122.4194"
    @State private var radius = 150.0
    @State private var inviteCode = ""
    @State private var phone = ""
    @State private var busy = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                WelcomeHero(height: 220)
                    .frame(maxWidth: .infinity)
            Form {
                Section("Who is using this phone?") {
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
                    TextField("Family name", text: $familyName)
                    TextField("Home address", text: $homeAddress)
                    TextField("Home latitude", text: $homeLat)
                    TextField("Home longitude", text: $homeLng)
                    Stepper("Geofence radius: \(Int(radius)) m", value: $radius, in: 50...500, step: 10)
                    TextField("Your phone for wake-up calls", text: $phone)
                        .keyboardType(.phonePad)
                } else {
                    TextField("6-character invite code", text: $inviteCode)
                        .textInputAutocapitalization(.characters)
                    if role == .parent {
                        TextField("Your phone for wake-up calls", text: $phone)
                            .keyboardType(.phonePad)
                    }
                }

                Button(role == .parent && creating ? "Create family" : "Join family") {
                    Task { await submit() }
                }
                .disabled(busy)
            }
            .scrollContentBackground(.hidden)
            .background(PorchBackground())
            .tint(Theme.accentAmber)
            .navigationTitle("Set up Porchlight")
            }
            .frame(maxWidth: .infinity)
            .clipped()
            .ignoresSafeArea(edges: .top)
        }
    }

    private func submit() async {
        busy = true
        defer { busy = false }
        do {
            if role == .parent && creating {
                _ = try await APIClient.shared.invoke("create-family", body: [
                    "name": familyName,
                    "home_address": homeAddress,
                    "home_lat": Double(homeLat) ?? 0,
                    "home_lng": Double(homeLng) ?? 0,
                    "geofence_radius_m": Int(radius),
                    "phone_e164": phone,
                    "display_name": model.displayName,
                    "timezone": TimeZone.current.identifier
                ])
            } else {
                _ = try await APIClient.shared.invoke("join-family", body: [
                    "invite_code": inviteCode,
                    "role": role.rawValue,
                    "phone_e164": phone,
                    "display_name": model.displayName
                ])
            }
            model.phoneE164 = phone
            await model.refreshFamily()
        } catch {
            model.errorMessage = error.localizedDescription
        }
    }
}

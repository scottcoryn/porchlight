import SwiftUI
import AuthenticationServices
import CryptoKit

struct AuthView: View {
    @EnvironmentObject private var model: AppModel
    @State private var email = ""
    @State private var password = ""
    @State private var displayName = ""
    @State private var isSignUp = false
    @State private var nonce = ""
    @State private var busy = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                WelcomeHero()
                VStack(alignment: .leading, spacing: 22) {
                    Text("Porchlight")
                        .font(Theme.titleFont)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text("Quiet overnight arrivals. A wake-up call only if curfew is missed.")
                        .font(Theme.bodyFont)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    PorchCard {
                        VStack(alignment: .leading, spacing: 12) {
                            Toggle("Preview Mode", isOn: Binding(
                                get: { model.demoMode },
                                set: { model.setDemoMode($0) }
                            ))
                            .tint(Theme.accentAmber)
                            Text("Explore sample data before setting up your family.")
                                .font(Theme.captionFont)
                                .foregroundStyle(Theme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    if model.demoMode {
                        Button("Enter Parent Mode") { model.signInDemo(role: .parent) }
                            .buttonStyle(PorchButtonStyle())
                        Button("Enter Teen Mode") { model.signInDemo(role: .teen) }
                            .buttonStyle(PorchButtonStyle(filled: false))
                    } else {
                        liveForm
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 36)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .clipped()
        .ignoresSafeArea(edges: .top)
        .background(PorchBackground())
    }

    private var liveForm: some View {
        VStack(spacing: 14) {
            if isSignUp {
                TextField("Your name", text: $displayName)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: .infinity)
            }
            TextField("Email", text: $email)
                .textInputAutocapitalization(.never)
                .keyboardType(.emailAddress)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: .infinity)
            SecureField("Password", text: $password)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: .infinity)

            Button(isSignUp ? "Create account" : "Sign in") {
                Task { await submitEmail() }
            }
            .buttonStyle(PorchButtonStyle())
            .disabled(busy)

            SignInWithAppleButton(.signIn) { request in
                nonce = randomNonce()
                request.requestedScopes = [.fullName, .email]
                request.nonce = sha256(nonce)
            } onCompletion: { result in
                Task { await handleApple(result) }
            }
            .signInWithAppleButtonStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 48)

            Button(isSignUp ? "Have an account? Sign in" : "Need an account? Sign up") {
                isSignUp.toggle()
            }
            .font(Theme.buttonFont)
            .foregroundStyle(Theme.accentAmber)

            if let error = model.errorMessage {
                Text(error).foregroundStyle(Theme.statusAlert).font(Theme.captionFont)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func submitEmail() async {
        busy = true
        defer { busy = false }
        do {
            let session = isSignUp
                ? try await APIClient.shared.signUp(email: email, password: password, displayName: displayName)
                : try await APIClient.shared.signIn(email: email, password: password)
            SessionStore.save(token: session.token, userId: session.userId)
            model.displayName = displayName
            model.isSignedIn = true
            await model.refreshFamily()
        } catch {
            model.errorMessage = error.localizedDescription
        }
    }

    private func handleApple(_ result: Result<ASAuthorization, Error>) async {
        switch result {
        case .failure(let error):
            model.errorMessage = error.localizedDescription
        case .success(let auth):
            guard
                let credential = auth.credential as? ASAuthorizationAppleIDCredential,
                let tokenData = credential.identityToken,
                let token = String(data: tokenData, encoding: .utf8)
            else { return }
            do {
                let session = try await APIClient.shared.signInWithApple(idToken: token, nonce: nonce)
                SessionStore.save(token: session.token, userId: session.userId)
                model.isSignedIn = true
                await model.refreshFamily()
            } catch {
                model.errorMessage = error.localizedDescription
            }
        }
    }

    private func randomNonce(length: Int = 32) -> String {
        let chars = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
        return String((0..<length).map { _ in chars.randomElement()! })
    }

    private func sha256(_ input: String) -> String {
        SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

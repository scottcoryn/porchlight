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

                    liveForm
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 36)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .clipped()
        .ignoresSafeArea(edges: .top)
        .background(TwilightBackground())
        .preferredColorScheme(.dark)
    }

    private var liveForm: some View {
        VStack(spacing: 14) {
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

            Text("or")
                .font(Theme.captionFont)
                .foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity)

            VStack(spacing: 12) {
                if isSignUp {
                    TextField("Your name", text: $displayName)
                        .textInputAutocapitalization(.words)
                        .twilightGlassField()
                }
                TextField("Email", text: $email)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.emailAddress)
                    .twilightGlassField()
                SecureField("Password", text: $password)
                    .twilightGlassField()
            }
            .twilightGlassCard()

            Button(isSignUp ? "Create account" : "Sign in") {
                Task { await submitEmail() }
            }
            .buttonStyle(PorchButtonStyle())
            .disabled(busy)

            Button(isSignUp ? "Have an account? Sign in" : "Need an account? Sign up") {
                isSignUp.toggle()
            }
            .font(Theme.buttonFont)
            .foregroundStyle(Theme.accentAmber)

            Button("Try Demo Mode") {
                model.signInDemo(role: .parent)
            }
            .buttonStyle(PorchButtonStyle(filled: false))

            if let error = model.errorMessage {
                Text(error).foregroundStyle(Theme.statusAlert).font(Theme.captionFont)
            }
        }
        .frame(maxWidth: .infinity)
        .onChange(of: isSignUp) { _, _ in
            model.clearAuthError()
        }
        .onChange(of: email) { _, _ in
            model.clearAuthError()
        }
        .onChange(of: password) { _, _ in
            model.clearAuthError()
        }
        .onAppear {
            model.clearAuthError()
        }
    }

    private func submitEmail() async {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPassword = password.trimmingCharacters(in: .whitespacesAndNewlines)
        if let message = AuthFormValidator.message(email: trimmedEmail, password: trimmedPassword, isSignUp: isSignUp) {
            model.errorMessage = message
            return
        }
        busy = true
        defer { busy = false }
        do {
            let session = isSignUp
                ? try await APIClient.shared.signUp(email: trimmedEmail, password: trimmedPassword, displayName: displayName)
                : try await APIClient.shared.signIn(email: trimmedEmail, password: trimmedPassword)
            SessionStore.save(token: session.token, userId: session.userId)
            model.displayName = displayName
            model.clearAuthError()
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

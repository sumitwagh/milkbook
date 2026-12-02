import SwiftUI
@preconcurrency import AuthenticationServices
import CryptoKit

// MARK: - Sign-in screen (used in onboarding and from Settings)

/// One sign-in screen for the whole app, matching the website’s sign-in page:
/// Sign in with Apple (when switched on), email sign-in / account creation, password reset,
/// and — during onboarding — continuing without an account.
struct AuthScreen: View {
    enum Context { case onboarding, sheet }

    let context: Context
    var onSignedIn: () -> Void
    var onSkip: (() -> Void)? = nil

    @Environment(SyncService.self) private var sync
    @State private var showEmail = false
    @State private var creating = false
    @State private var email = ""
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?
    @State private var info: String?
    @FocusState private var focus: Field?

    private enum Field { case email, password }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                header
                    .padding(.top, context == .onboarding ? 28 : 8)

                VStack(spacing: 12) {
                    if sync.signInWithAppleAvailable {
                        AppleSignInButton(onError: { error = $0.isEmpty ? nil : $0; info = nil }, onSuccess: onSignedIn, busy: $busy)
                        if !showEmail {
                            Button {
                                withAnimation(.snappy) { showEmail = true }
                                focus = .email
                            } label: {
                                Label("Continue with email", systemImage: "envelope.fill")
                                    .font(.body.weight(.semibold))
                                    .frame(maxWidth: .infinity, minHeight: 50)
                            }
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.roundedRectangle(radius: 12))
                            .tint(.primary)
                        }
                    }
                    if showEmail || !sync.signInWithAppleAvailable {
                        if sync.signInWithAppleAvailable { divider }
                        emailForm
                    }
                }

                if let error { message(error, color: .missRed, icon: "exclamationmark.circle.fill") }
                if let info { message(info, color: .okGreen, icon: "checkmark.circle.fill") }

                if let onSkip {
                    VStack(spacing: 6) {
                        Button("Continue without an account", action: onSkip)
                            .font(.body.weight(.semibold))
                            .frame(minHeight: 44)
                        Text("Records stay on this \(UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"). You can sign in later from Settings.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.top, 4)
                }

                legal
                    .padding(.bottom, 24)
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: 460)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(.systemGroupedBackground))
        .task { await sync.loadAuthSettings() }
        .disabled(busy)
        .overlay {
            if busy {
                ProgressView()
                    .controlSize(.large)
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }

    private var header: some View {
        VStack(spacing: 14) {
            AppMark(size: 72)
            VStack(spacing: 6) {
                Text(creating ? "Create your account" : "Sign in to MilkBook")
                    .font(.title.bold())
                    .multilineTextAlignment(.center)
                Text("Sync with the MilkBook website and share your records with family.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private var divider: some View {
        HStack(spacing: 12) {
            Rectangle().fill(Color(.separator)).frame(height: 0.5)
            Text("or").font(.footnote).foregroundStyle(.secondary)
            Rectangle().fill(Color(.separator)).frame(height: 0.5)
        }
        .padding(.vertical, 4)
    }

    private var emailForm: some View {
        VStack(spacing: 12) {
            Picker("Mode", selection: $creating) {
                Text("Sign in").tag(false)
                Text("Create account").tag(true)
            }
            .pickerStyle(.segmented)
            .onChange(of: creating) { error = nil; info = nil }

            VStack(spacing: 0) {
                TextField("Email", text: $email)
                    .keyboardType(.emailAddress)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .email)
                    .submitLabel(.next)
                    .onSubmit { focus = .password }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 50)
                Divider().padding(.leading, 14)
                SecureField(creating ? "Password (8+ characters)" : "Password", text: $password)
                    .textContentType(creating ? .newPassword : .password)
                    .focused($focus, equals: .password)
                    .submitLabel(.go)
                    .onSubmit { Task { await submit() } }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 50)
            }
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            Button {
                Task { await submit() }
            } label: {
                Text(creating ? "Create account" : "Sign in")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.roundedRectangle(radius: 12))

            if !creating {
                Button("Forgot password?") { Task { await resetPassword() } }
                    .font(.subheadline)
                    .frame(minHeight: 36)
            }
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private func message(_ text: String, color: Color, icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(.subheadline)
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var legal: some View {
        Text(LocalizedStringKey("By continuing you agree to the [Terms of Use](\(AppConfig.termsURL.absoluteString)) and [Privacy Policy](\(AppConfig.privacyURL.absoluteString))."))
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
    }

    private func resetPassword() async {
        focus = nil
        let e = email.trimmingCharacters(in: .whitespaces)
        guard e.contains("@"), e.contains(".") else { error = "Enter your email above, then tap “Forgot password?”."; focus = .email; return }
        busy = true; error = nil; info = nil
        do {
            try await sync.requestPasswordReset(email: e)
            info = "If that email has an account, we’ve sent a link to set a new password."
        } catch is URLError {
            error = "No internet connection."
        } catch {
            let m = error.localizedDescription
            self.error = m.localizedCaseInsensitiveContains("second") ? "Please wait a minute before asking for another link." : m
        }
        busy = false
    }

    private func submit() async {
        focus = nil
        let e = email.trimmingCharacters(in: .whitespaces)
        guard e.contains("@"), e.contains(".") else { error = "Enter a valid email address."; return }
        guard password.count >= (creating ? 8 : 6) else {
            error = creating ? "Use at least 8 characters for your password." : "Password must be at least 6 characters."; return
        }
        busy = true; error = nil; info = nil
        do {
            if creating {
                if try await sync.signUp(email: e, password: password) {
                    busy = false
                    onSignedIn()
                    return
                }
                creating = false
                info = "Account created. Open the confirmation link we emailed to \(e), then sign in here."
            } else {
                try await sync.signIn(email: e, password: password)
                busy = false
                onSignedIn()
                return
            }
        } catch is URLError {
            error = "No internet connection."
        } catch {
            self.error = error.localizedDescription
        }
        busy = false
    }
}

/// Sign-in screen shown from Settings.
struct AuthSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            AuthScreen(context: .sheet, onSignedIn: { dismiss() })
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

/// The MilkBook mark: a milk drop on the brand gradient.
struct AppMark: View {
    var size: CGFloat = 64

    var body: some View {
        Image(systemName: "drop.fill")
            .font(.system(size: size * 0.48, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                LinearGradient(colors: [.brand, .brandDeep], startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            )
            .shadow(color: .brand.opacity(0.3), radius: size * 0.15, y: size * 0.08)
            .accessibilityHidden(true)
    }
}

// MARK: - Sign in with Apple

/// Apple’s own button (as the Human Interface Guidelines require), shown at least as prominently as other options.
/// Only the email scope is requested; the nonce is hashed for Apple and sent raw to the server, which checks they match.
struct AppleSignInButton: View {
    @Environment(SyncService.self) private var sync
    @Environment(\.colorScheme) private var scheme
    var onError: (String) -> Void
    var onSuccess: () -> Void
    @Binding var busy: Bool
    @State private var nonce = ""

    var body: some View {
        SignInWithAppleButton(.continue) { req in
            nonce = Self.randomNonce()
            req.requestedScopes = [.email]
            req.nonce = Self.sha256(nonce)
        } onCompletion: { result in
            switch result {
            case .success(let auth):
                guard let cred = auth.credential as? ASAuthorizationAppleIDCredential,
                      let tokenData = cred.identityToken, let token = String(data: tokenData, encoding: .utf8) else {
                    onError("Couldn’t sign in with Apple. Try again."); return
                }
                busy = true
                Task {
                    do {
                        try await sync.signInWithApple(idToken: token, nonce: nonce, appleUserID: cred.user)
                        busy = false
                        onSuccess()
                    } catch is URLError {
                        busy = false
                        onError("No internet connection.")
                    } catch {
                        busy = false
                        onError(error.localizedDescription)
                    }
                }
            case .failure(let e):
                onError(Self.message(for: e))
            }
        }
        .signInWithAppleButtonStyle(scheme == .dark ? .white : .black)
        .frame(height: 50)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    static func message(for e: Error) -> String {
        guard let code = (e as? ASAuthorizationError)?.code else { return "Couldn’t sign in with Apple. Try again." }
        switch code {
        case .canceled: return ""
        case .unknown: return "Sign in with Apple isn’t available in this build. Please use your email for now."
        default: return "Couldn’t sign in with Apple. Try again."
        }
    }

    static func randomNonce(_ length: Int = 32) -> String {
        let chars = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
        var gen = SystemRandomNumberGenerator()
        return String((0..<length).map { _ in chars[Int(gen.next() % UInt64(chars.count))] })
    }

    static func sha256(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// Asks Apple to confirm the user again and returns a fresh authorization code.
/// Used before deleting an account, so its Sign in with Apple tokens can be revoked.
@MainActor
final class AppleReauthorizer: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    private var continuation: CheckedContinuation<String, Error>?
    private var controller: ASAuthorizationController?

    func authorizationCode() async throws -> String {
        let req = ASAuthorizationAppleIDProvider().createRequest()
        req.requestedScopes = []
        let c = ASAuthorizationController(authorizationRequests: [req])
        c.delegate = self
        c.presentationContextProvider = self
        controller = c
        return try await withCheckedThrowingContinuation { cont in
            continuation = cont
            c.performRequests()
        }
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        if let cred = authorization.credential as? ASAuthorizationAppleIDCredential,
           let data = cred.authorizationCode, let code = String(data: data, encoding: .utf8) {
            continuation?.resume(returning: code)
        } else {
            continuation?.resume(throwing: SyncError.message("Apple didn’t confirm your account."))
        }
        continuation = nil
        self.controller = nil
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        continuation?.resume(throwing: error)
        continuation = nil
        self.controller = nil
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first { $0.isKeyWindow } ?? scenes.first?.windows.first ?? ASPresentationAnchor()
    }
}

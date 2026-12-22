import AuthenticationServices
import SwiftUI

/// Sits in the household sheet while signed out. The app works without it.
struct SignInView: View {
  @Environment(Account.self) private var account
  @Environment(\.webAuthenticationSession) private var browser
  @Environment(\.colorScheme) private var colorScheme

  @State private var nonce = ""
  @State private var email = ""
  @State private var password = ""
  @State private var showEmail = false
  @State private var busy = false
  @State private var problem: String?

  var body: some View {
    VStack(spacing: 12) {
      Text(account.invite == nil
        ? "Sign in to have your timers on all your devices, and to ring for other people at home."
        : "Sign in to join the household you were invited to.")
        .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 6)

      SignInWithAppleButton(.continue) { request in
        nonce = UUID().uuidString + UUID().uuidString
        request.requestedScopes = [.fullName, .email]
        request.nonce = Server.sha256Hex(nonce)
      } onCompletion: { result in apple(result) }
        .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
        // It keeps the style it was made with.
        .id(colorScheme)
        .frame(height: 54).clipShape(.capsule)

      Button("Continue with Google", action: google).buttonStyle(WideButton.quiet)

      if showEmail {
        TextField("Email", text: $email).textContentType(.username).keyboardType(.emailAddress)
          .textInputAutocapitalization(.never).autocorrectionDisabled().frame(minHeight: 44)
        Divider()
        SecureField("Password", text: $password).textContentType(.password).onSubmit(withEmail).frame(minHeight: 44)
        Button("Sign in", action: withEmail).buttonStyle(WideButton.main).disabled(email.isEmpty || password.isEmpty)
      } else {
        Button("Use email instead") { withAnimation { showEmail = true } }.buttonStyle(.borderless).frame(minHeight: 44)
      }

      if busy { ProgressView() }
      if let problem { Text(problem).foregroundStyle(.red) }
    }
    .padding(.vertical, 8).disabled(busy)
  }

  private func finish(_ token: @escaping () async throws -> String) {
    busy = true
    problem = nil
    Task {
      do { try await account.signIn(with: token()) } catch ASWebAuthenticationSessionError.canceledLogin {} catch {
        problem = error.localizedDescription
      }
      busy = false
    }
  }

  private func apple(_ result: Result<ASAuthorization, any Error>) {
    switch result {
    case .failure(ASAuthorizationError.canceled): break
    case .failure(let error): problem = error.localizedDescription
    case .success(let done):
      guard let id = done.credential as? ASAuthorizationAppleIDCredential, let data = id.identityToken else { return }
      let (raw, first, last) = (nonce, id.fullName?.givenName, id.fullName?.familyName)
      finish {
        try await Server.signIn(appleToken: String(decoding: data, as: UTF8.self), nonce: raw, first: first, last: last)
      }
    }
  }

  private func google() {
    finish {
      try await Server.finishGoogle(
        browser.authenticate(using: Server.googleSignIn, callback: .customScheme(Server.scheme), additionalHeaderFields: [:]))
    }
  }

  private func withEmail() {
    let (email, password) = (email.trimmingCharacters(in: .whitespaces), password)
    finish { try await Server.signIn(email: email, password: password) }
  }
}

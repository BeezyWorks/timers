import AuthenticationServices
import SwiftUI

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
    ScrollView {
      VStack(spacing: 14) {
        Image(systemName: "timer").font(.system(size: 64, weight: .medium)).foregroundStyle(.tint)
          .accessibilityHidden(true)
        Text("Timers").font(.largeTitle.bold())
        Text(account.invite == nil
          ? "Use the same sign-in as your other Baderech apps, so your timers find you."
          : "Sign in to join the household you were invited to.")
          .foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.bottom, 20)

        SignInWithAppleButton(.continue) { request in
          nonce = UUID().uuidString + UUID().uuidString
          request.requestedScopes = [.fullName, .email]
          request.nonce = Server.sha256Hex(nonce)
        } onCompletion: { result in apple(result) }
          .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
          .frame(height: 50).clipShape(.capsule)

        Button { google() } label: { Text("Continue with Google").frame(maxWidth: .infinity) }
          .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.extraLarge)

        if showEmail {
          VStack(spacing: 10) {
            TextField("Email", text: $email).textContentType(.username).keyboardType(.emailAddress)
              .textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField("Password", text: $password).textContentType(.password).onSubmit(withEmail)
            Button(action: withEmail) { Text("Sign in").frame(maxWidth: .infinity) }
              .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
              .disabled(email.isEmpty || password.isEmpty)
          }
          .textFieldStyle(.roundedBorder).padding(.top, 6)
        } else {
          Button("Use email instead") { withAnimation { showEmail = true } }.padding(.top, 6)
        }

        if busy { ProgressView() }
        if let problem { Text(problem).foregroundStyle(.red).multilineTextAlignment(.center) }
      }
      .padding(28).frame(maxWidth: 420).frame(maxWidth: .infinity)
    }
    .defaultScrollAnchor(.center).scrollBounceBehavior(.basedOnSize).disabled(busy)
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

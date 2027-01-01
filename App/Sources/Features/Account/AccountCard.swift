import AppCore
import AuthenticationServices
import CryptoKit
import SwiftUI

/// The account in Settings: sign in, or what is synced and the way out.
struct AccountCard: View {
    @Environment(AccountSession.self) private var account
    @Environment(AppStore.self) private var store
    @Environment(SavedMatchStore.self) private var savedMatches
    @Environment(OnlineSession.self) private var online: OnlineSession?
    @State private var confirmSignOut = false
    @State private var confirmUnsynced = false
    @State private var confirmDelete = false
    @State private var deleteFailed = false
    @State private var working = false

    var body: some View {
        VStack(spacing: 0) {
            if account.isSignedIn { signedIn } else { signedOut }
        }
        .disabled(working)
        .alert("Sign out?", isPresented: $confirmSignOut) {
            Button("Sign Out", role: .destructive) { signOut(anyway: false) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your progress stays in your account and leaves this phone. "
                + (hasSavedMatch ? "The match in progress on this phone is closed." : "Sign in again to get it back."))
        }
        .alert("Not everything is synced", isPresented: $confirmUnsynced) {
            Button("Sign Out Anyway", role: .destructive) { signOut(anyway: true) }
            Button("Stay Signed In", role: .cancel) {}
        } message: {
            Text("The server can\u{2019}t be reached. Games that are only on this phone would be lost.")
        }
        .alert("Delete your account?", isPresented: $confirmDelete) {
            Button("Delete Account", role: .destructive, action: delete)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes your profile, history and games from the server for good and signs out your other phones. "
                + "What is on this phone stays here.")
        }
        .alert("Couldn\u{2019}t delete the account", isPresented: $deleteFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(account.isSignedIn ? "Check your connection and try again." : "Sign in again, then delete it.")
        }
    }

    private var hasSavedMatch: Bool { savedMatches.status != .none }

    private var signedOut: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Keep your progress").font(.system(size: 18, weight: .semibold)).foregroundStyle(Palette.ink)
                Text("Sign in to find your profile, settings, history and games on any iPhone.")
                    .font(.footnote)
                    .foregroundStyle(Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            AppleSignInButton()
            if let problem = account.problem { note(problem.message) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var signedIn: some View {
        HStack(spacing: 12) {
            IconTile(systemImage: "person.crop.circle.badge.checkmark", color: Palette.sage500)
            VStack(alignment: .leading, spacing: 2) {
                Text("Signed in with Apple").font(.system(size: 16.5)).foregroundStyle(Palette.ink)
                Text(syncText).font(.footnote).foregroundStyle(Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("accountSync")
            }
            Spacer(minLength: 8)
            if account.sync == .running || working { ProgressView() }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 54)
        Divider().overlay(Palette.divider).padding(.leading, 56)
        if case .failed(let problem) = account.sync, problem != .updateNeeded {
            action("Sync now", icon: "arrow.triangle.2.circlepath", tile: Palette.gold) { account.syncInBackground() }
            Divider().overlay(Palette.divider).padding(.leading, 56)
        }
        action("Sign out", icon: "rectangle.portrait.and.arrow.right", tile: Color(hex: 0xA89E8A)) { confirmSignOut = true }
            .disabled(online?.savedMatch != nil)
            .accessibilityIdentifier("accountSignOut")
        if online?.savedMatch != nil {
            note("Finish your online match before you sign out.").padding(.horizontal, 14).padding(.bottom, 12)
        }
        Divider().overlay(Palette.divider).padding(.leading, 56)
        action("Delete account", icon: "trash.fill", tile: Color(hex: 0xB4574A)) { confirmDelete = true }
            .accessibilityIdentifier("accountDelete")
    }

    private var syncText: String {
        switch account.sync {
        case .idle, .running: "Syncing\u{2026}"
        case .done: "Everything is in your account."
        case .failed(let problem): problem.message
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
    }

    private func action(_ title: String, icon: String, tile: Color, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 12) {
                IconTile(systemImage: icon, color: tile)
                Text(title).font(.system(size: 16.5)).foregroundStyle(Palette.ink)
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func signOut(anyway: Bool) {
        working = true
        Task {
            if await account.signOut(anyway: anyway) {
                savedMatches.dropForSignOut()
            } else {
                confirmUnsynced = true
            }
            working = false
        }
    }

    private func delete() {
        working = true
        Task {
            deleteFailed = !(await account.deleteAccount())
            working = false
        }
    }
}

/// Apple's own button. With `-uiTestAccount` a plain one that signs in at once: tests cannot use Apple's sheet.
struct AppleSignInButton: View {
    var label: SignInWithAppleButton.Label = .signIn
    var height: CGFloat = 50
    @Environment(AccountSession.self) private var account
    @State private var nonce = ""

    var body: some View {
        Group {
            if ProcessInfo.processInfo.arguments.contains("-uiTestAccount") {
                Button("Sign in with Apple") {
                    let name = ProcessInfo.processInfo.arguments.contains("-uiTestSignUp") ? "Alex" : nil
                    Task { await account.signIn(identityToken: "ui-test", nonce: "ui-test", name: name) }
                }
                .buttonStyle(.primary(height: height))
            } else {
                SignInWithAppleButton(label, onRequest: ask, onCompletion: answer)
                    .signInWithAppleButtonStyle(.black)
                    .frame(height: height)
                    .clipShape(Capsule())
            }
        }
        .disabled(account.isSigningIn)
        .opacity(account.isSigningIn ? 0.5 : 1)
        .accessibilityIdentifier("signInWithApple")
    }

    private func ask(_ request: ASAuthorizationAppleIDRequest) {
        // 244 random bits. Apple signs its hash, so the token is good for this one request only.
        nonce = UUID().uuidString + UUID().uuidString
        request.requestedScopes = [.fullName]
        request.nonce = SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func answer(_ result: Result<ASAuthorization, any Error>) {
        switch result {
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let token = credential.identityToken else { return account.signInFailed() }
            let nonce = nonce
            Task {
                await account.signIn(identityToken: String(decoding: token, as: UTF8.self), nonce: nonce,
                                     name: credential.fullName?.givenName)
            }
        case .failure(let error):
            // Closing Apple's sheet is not a problem to report.
            if (error as? ASAuthorizationError)?.code != .canceled { account.signInFailed() }
        }
    }
}

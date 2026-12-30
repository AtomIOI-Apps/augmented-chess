import AppCore
import SwiftUI

/// The first launch: create an account with Apple or play without one, then a welcome in front of the
/// open gate. The garden is the Play tab's own, so the home screen appears in the same place.
struct SignUpView: View {
    /// True when the first match should start at once.
    let onDone: (_ plays: Bool) -> Void

    @Environment(AccountSession.self) private var account: AccountSession?
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isGuest = false
    /// Where the title ends and the buttons begin; the arch stands between them.
    @State private var titleFoot: CGFloat?
    @State private var buttonsTop: CGFloat?
    /// The place the layout leaves for Pawnie, who is one view behind both screens.
    @State private var pawniePlace: CGRect?

    private enum Step: Equatable {
        case create, guest
        /// Nil: signed in, but the account could not be read yet.
        case welcome(AccountSession.Found?)
    }

    private var step: Step {
        if isGuest { return .guest }
        guard let account, account.isSignedIn else { return .create }
        // Old games may still be on their way; the welcome does not wait for them.
        if account.found == nil, account.isSigningIn { return .create }
        return .welcome(account.found)
    }

    var body: some View {
        GeometryReader { g in
            // The iPhones without a home indicator are the short ones.
            let short = g.safeAreaInsets.bottom == 0
            fitting {
                if step == .create {
                    create(short: short)
                } else {
                    welcome(screen: g.size.height + g.safeAreaInsets.top + g.safeAreaInsets.bottom, top: g.safeAreaInsets.top)
                }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .background { pawnie }
        .background { ground }
        .animation(reduceMotion ? Motion.fade : Motion.hero, value: step)
        .onChange(of: step) { _, _ in AccessibilityNotification.ScreenChanged().post() }
        .onChange(of: account?.problem) { _, problem in
            if let problem { AccessibilityNotification.Announcement(problem.signUpTitle).post() }
        }
        .task {
            _ = await Pawnie.load()
            await GardenBoard.shared.prepare(GardenBoard.Look(profile: store.profile))
        }
    }

    /// Scrolls only when large text leaves no other way.
    private func fitting(@ViewBuilder _ content: () -> some View) -> some View {
        let screen = content()
        return ViewThatFits(in: .vertical) {
            screen
            ScrollView { screen }.scrollIndicators(.hidden)
        }
    }

    // MARK: Garden

    private var ground: some View {
        GeometryReader { g in
            let height = g.size.height
            let title = titleFoot ?? height * 0.28, buttons = buttonsTop ?? height * 0.77
            let creating = step == .create
            ZStack {
                GardenArchView(top: creating ? title + 8 : height * GardenCamera.archAtRest.top,
                               foot: creating ? buttons + 10 : height * GardenCamera.archAtRest.foot,
                               gate: 0.6, board: GardenBoard.Look(profile: store.profile))
                if creating {
                    LinearGradient(stops: [
                        .init(color: Palette.parchmentTop.opacity(0.72), location: 0),
                        .init(color: Palette.parchmentTop.opacity(0.72), location: title / height),
                        .init(color: Palette.parchmentTop.opacity(0), location: min(1, (title + 50) / height)),
                    ], startPoint: .top, endPoint: .bottom)
                    LinearGradient(stops: [
                        .init(color: Palette.parchment.opacity(0), location: max(0, (buttons - 60) / height)),
                        .init(color: Palette.parchment, location: min(1, (buttons + 14) / height)),
                    ], startPoint: .top, endPoint: .bottom)
                }
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    // MARK: Pawnie

    private func pawnieSlot(creating: Bool) -> some View {
        Color.clear
            .aspectRatio(PawnieView.size.width / PawnieView.size.height, contentMode: .fit)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { place in
                // The screen that is leaving no longer counts.
                if creating == (step == .create) { pawniePlace = place }
            }
    }

    private var pawnie: some View {
        GeometryReader { _ in
            if let place = pawniePlace {
                PawnieView(waves: step != .create)
                    .scaleEffect(place.height / PawnieView.size.height)
                    .position(x: place.midX, y: place.midY)
                    .animation(reduceMotion ? nil : Motion.hero, value: place)
            }
        }
        .ignoresSafeArea()
    }

    /// The share of the arch that is stone and roses above its opening.
    private static let archVault: CGFloat = 0.2

    /// Keeps the mascot's head below the roses, and gives way before the mascot gets too small.
    private func headroom(_ height: CGFloat) -> some View {
        Color.clear.frame(minHeight: 0, idealHeight: 0, maxHeight: max(0, height)).layoutPriority(1)
    }

    // MARK: Create an account

    private func create(short: Bool) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                Text("Create your\naccount")
                    .font(Typo.display(short ? 34 : 42))
                    .foregroundStyle(Palette.ink)
                    .accessibilityLabel("Create your account")
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("signUpTitle")
                Text("Keep your level, games and settings on any iPhone.")
                    .font(.body.weight(.medium))
                    .foregroundStyle(Palette.titleInk)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, short ? 6 : 33)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { titleFoot = $0 }

            headroom(8 + Self.archVault * ((buttonsTop ?? 0) - (titleFoot ?? 0)))
            pawnieSlot(creating: true)
                .frame(maxHeight: 240)
                .frame(minHeight: 72, idealHeight: 72, maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, short || problem != nil ? 14 : 62)

            if let problem { notice(problem).padding(.bottom, 14) }

            VStack(spacing: 12) {
                if account?.isSigningIn == true { waiting } else { choices }
            }
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { buttonsTop = $0 }
        }
        .padding(.horizontal, short ? 24 : 32)
        .padding(.bottom, short ? 14 : 8)
        .frame(maxWidth: .infinity)
    }

    private var problem: AccountError? {
        account?.isSigningIn == true ? nil : account?.problem
    }

    @ViewBuilder private var choices: some View {
        AppleSignInButton(label: .continue, height: 56)
        Button("Play without an account") { isGuest = true }
            .buttonStyle(.outlined)
            .accessibilityIdentifier("signUpGuest")
        VStack(spacing: 0) {
            Text("We only ask Apple for your name.")
            if let policy = AppFeatures.privacyPolicy {
                Link(destination: policy) {
                    Text("Privacy policy").underline().fontWeight(.semibold).frame(minHeight: 44)
                }
            }
        }
        .font(.footnote)
        .foregroundStyle(Palette.titleInk)
    }

    @ViewBuilder private var waiting: some View {
        HStack(spacing: 12) {
            ProgressView().tint(.white)
            Text("Setting up your account\u{2026}").font(.headline)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, minHeight: 56)
        .background(Capsule().fill(Palette.ink))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("signUpWaiting")
        Text("This usually takes a moment.")
            .font(.subheadline)
            .foregroundStyle(Palette.titleInk)
            // As tall as the choices, so nothing above moves.
            .frame(minHeight: 86, alignment: .top)
    }

    private func notice(_ problem: AccountError) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.circle").font(.title3).foregroundStyle(Palette.loss)
            VStack(alignment: .leading, spacing: 2) {
                Text(problem.signUpTitle).fontWeight(.semibold).foregroundStyle(Palette.loss)
                Text(problem.signUpAdvice).foregroundStyle(Palette.ink)
            }
            .font(.subheadline)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Palette.lossTint)
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Palette.loss, lineWidth: 1))
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("signUpProblem")
    }

    // MARK: Welcome

    private func welcome(screen: CGFloat, top: CGFloat) -> some View {
        let arch = GardenCamera.archAtRest
        let opening = screen * (arch.top + Self.archVault * (arch.foot - arch.top))
        let crest: CGFloat = 60
        return VStack(spacing: 0) {
            // Where the start screen has it.
            Avatar(profile: store.profile, size: 41, ring: 2.5)
                .padding(.trailing, 46 + 10)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, 18)
                .padding(.top, 6)
                .frame(height: crest, alignment: .top)
                .accessibilityHidden(true)
            headroom(opening - top - crest)
            pawnieSlot(creating: false)
                .frame(maxHeight: 280)
                .frame(minHeight: 72, idealHeight: 72, maxHeight: .infinity, alignment: .bottom)
                // It stands behind the card.
                .padding(.bottom, -36)
            card.padding(.horizontal, 21)
            VStack(spacing: 12) {
                if step == .welcome(.existing) {
                    Button("Continue") { onDone(false) }
                        .buttonStyle(.primary(deep: true, scales: true))
                        .accessibilityIdentifier("signUpContinue")
                } else {
                    Button("Play \(rival)") { onDone(true) }
                        .buttonStyle(.primary(deep: true, scales: true))
                        .accessibilityIdentifier("signUpPlay")
                    Button("Look around first") { onDone(false) }
                        .buttonStyle(.outlined)
                        .accessibilityIdentifier("signUpLookAround")
                }
            }
            .padding(.horizontal, 32)
            .padding(.top, 36)
            .padding(.bottom, 24)
        }
        .transition(.opacity)
    }

    private var rival: String { store.profile.prefs.casual.bot.name }

    private var card: some View {
        let words = greeting
        return VStack(spacing: 8) {
            Text(words.caption).capsStyle()
            Text(words.title)
                .font(Typo.display(34))
                .foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("signUpWelcome")
            Text(words.text).font(.body).foregroundStyle(Palette.titleInk)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 24)
        .padding(.vertical, 26)
        .frame(maxWidth: .infinity)
        .cardSurface(radius: 32)
        .overlay(alignment: .bottom) {
            CardPointer().fill(Color(hex: 0xF9F5EC)).frame(width: 36, height: 17).offset(y: 16)
        }
    }

    private var greeting: (caption: String, title: String, text: String) {
        // Apple hands the name over only the first time, and the player may keep it back.
        let name = store.profile.name == PlayerProfile().name ? "" : ", \(store.profile.name)"
        switch step {
        case .create, .guest:
            return ("Playing as a guest", "Welcome", "Your progress stays on this iPhone. Create an account any time in Settings.")
        case .welcome(.newAccount?):
            return ("Your account is ready", "Welcome\(name)",
                    "Ready for your first match? \(rival) plays gently and is a good place to start.")
        case .welcome(.existing?):
            return ("Signed in with Apple", "Welcome back\(name)", "Your games and settings are on this iPhone again.")
        case .welcome(nil):
            var text = "Your account syncs in a moment."
            if case .failed(let problem) = account?.sync { text = problem.message }
            return ("Signed in with Apple", "Welcome\(name)", text)
        }
    }
}

/// Points from the card at the main button below it.
private struct CardPointer: Shape {
    func path(in r: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: r.minX, y: r.minY))
        path.addCurve(to: CGPoint(x: r.midX, y: r.maxY),
                      control1: CGPoint(x: r.minX + r.width * 0.28, y: r.minY),
                      control2: CGPoint(x: r.minX + r.width * 0.36, y: r.maxY))
        path.addCurve(to: CGPoint(x: r.maxX, y: r.minY),
                      control1: CGPoint(x: r.maxX - r.width * 0.36, y: r.maxY),
                      control2: CGPoint(x: r.maxX - r.width * 0.28, y: r.minY))
        path.closeSubpath()
        return path
    }
}

private extension AccountError {
    /// A new player has no progress to worry about, so this differs from `message`.
    var signUpTitle: String {
        switch self {
        case .offline: "Can\u{2019}t reach the server."
        case .refused, .signedOut: "Signing in didn\u{2019}t work."
        case .busy, .missing, .tooBig, .updateNeeded: "The server is busy."
        }
    }

    var signUpAdvice: String {
        switch self {
        case .offline: "Check your connection and try again, or play now and sign in later."
        case .refused, .signedOut: "Please try again, or play now and sign in later."
        case .busy, .missing, .tooBig, .updateNeeded: "Try again in a few minutes, or play now and sign in later."
        }
    }
}

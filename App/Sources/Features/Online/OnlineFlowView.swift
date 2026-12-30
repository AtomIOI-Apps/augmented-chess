import SwiftUI
import UIKit
import AppCore

/// Which door into an online game was opened.
enum OnlineEntry: String, Identifiable {
    case create, join, rejoin
    var id: String { rawValue }
}

/// Create, code, join and "friend joined", as full screens that follow the session's phase.
struct OnlineFlowView: View {
    let entry: OnlineEntry
    let session: OnlineSession
    let onClose: () -> Void

    @Environment(AppStore.self) private var store
    @Environment(\.openURL) private var openURL
    @State private var name = ""
    @State private var code = ""
    @State private var submittedCode = ""
    @State private var copies = 0
    @State private var copied = false
    @FocusState private var focused: Bool
    /// The match on screen. It stays here while the screen closes, after the session let go of it.
    @State private var match: MatchController?

    private var boardMatch: MatchController? {
        switch session.phase {
        case .loading, .playing, .finished: session.controller
        case .idle, .connecting, .waitingForFriend, .failed: nil
        }
    }

    private var timeControl: TimeControl { store.profile.prefs.duel.onlineTimeControl }
    private var kind: GameKind { store.profile.prefs.kind }
    private var connecting: Bool { session.phase == .connecting }

    private var failure: OnlineFailureCopy? {
        guard case .failed(let reason) = session.phase else { return nil }
        return OnlineFailureCopy.of(reason, whileWaiting: session.lostWhileWaiting)
    }

    /// Code problems on the join screen are shown under the field; everything else interrupts.
    private var alertCopy: OnlineFailureCopy? {
        guard let failure, !(entry == .join && failure.action == .editCode) else { return nil }
        return failure
    }

    private var title: String {
        switch session.phase {
        case .waitingForFriend: "Invite a friend"
        case .loading, .playing, .finished: "Friend Duel"
        case .idle, .connecting, .failed:
            switch entry {
            case .create: "Create game"
            case .join: "Join a game"
            case .rejoin: "Friend Duel"
            }
        }
    }

    private var entryScreens: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) { content }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .pushedScreen(title)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: close) { Image(systemName: "chevron.left") }
                        .accessibilityLabel("Back")
                        .accessibilityIdentifier("onlineBack")
                }
            }
        }
    }

    var body: some View {
        // A ZStack, so the modifiers below apply once, not to each screen.
        ZStack {
            if let match {
                MatchView(setup: match.setup, onExit: onClose, online: OnlineMatch(session: session, entry: entry, controller: match))
                    .id(match.setup.id)
            } else {
                entryScreens
            }
        }
        .onChange(of: boardMatch?.setup.id) { _, _ in
            if let boardMatch { match = boardMatch }
        }
        .onAppear {
            name = store.profile.name
            match = boardMatch
            if entry == .rejoin { return session.rejoin() }
            // A game that ended while its screen was closed is not shown again.
            if case .failed = session.phase { session.cancel() }
            if session.phase == .finished { leaveFinished() }
            match = boardMatch
        }
        .alert(alertCopy?.title ?? "", isPresented: Binding(get: { alertCopy != nil }, set: { _ in }),
               presenting: alertCopy) { copy in
            switch copy.action {
            case .tryAgain:
                // Over a match, trying again would open a new game.
                if match == nil { Button("Try again") { retry() } }
                Button("Back to Play", role: .cancel) { close() }
            case .update:
                Button("Update the app") {
                    if let testFlight = URL(string: "itms-beta://") { openURL(testFlight) }
                    close()
                }
                Button("Not now", role: .cancel) { close() }
            case .back, .editCode:
                Button("Back to Play", role: .cancel) { close() }
            }
        } message: { copy in
            Text(copy.message)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch session.phase {
        case .waitingForFriend(let gameCode):
            codeScreen(gameCode)
        case .loading, .playing, .finished:
            // The match screen takes over at once.
            EmptyView()
        case .idle, .connecting, .failed:
            switch entry {
            case .create: createForm
            case .join: joinForm
            case .rejoin: rejoining
            }
        }
    }

    // MARK: - Create

    @ViewBuilder
    private var createForm: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Time control").font(Typo.section).foregroundStyle(Palette.sage900)
                HStack(spacing: 8) {
                    ForEach(OnlineSession.timeControls) { tc in
                        Chip(title: tc.label, selected: tc == timeControl) {
                            store.updatePrefs { $0.duel.onlineTimeControl = tc }
                        }
                    }
                }
            }
            if AppFeatures.augmentDrafts {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Game").font(Typo.section).foregroundStyle(Palette.sage900)
                    GameKindPicker()
                }
            }
            nameField
        }
        .padding(16)
        .cardSurface()
        note("Sides are picked at random.")
        primary(connecting ? "Creating…" : "Create", enabled: !connecting, action: submitCreate)
            .accessibilityIdentifier("createOnline")
    }

    /// The username of the profile. Changed here, it changes there.
    private var nameField: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Username").font(Typo.section).foregroundStyle(Palette.sage900)
            TextField("", text: $name, prompt: Text("Player").foregroundStyle(Palette.ink2.opacity(0.75)))
                .font(.system(size: 17))
                .foregroundStyle(Palette.ink)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .padding(.horizontal, 14)
                .frame(height: 48)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.field))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Palette.hairline.opacity(0.7), lineWidth: 1))
                .accessibilityLabel("Username")
                .accessibilityIdentifier("onlineName")
                .onChange(of: name) { _, typed in
                    if typed.count > PlayerProfile.nameLimit { name = String(typed.prefix(PlayerProfile.nameLimit)) }
                }
        }
    }

    // MARK: - Code

    @ViewBuilder
    private func codeScreen(_ gameCode: String) -> some View {
        VStack(spacing: 10) {
            Text("Your game code").capsStyle()
            Text(gameCode)
                .font(.system(size: 45, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .accessibilityLabel("Game code, \(OnlineCode.spoken(gameCode))")
                .accessibilityIdentifier("gameCode")
            ShareLink(item: OnlineCode.shareText(gameCode)) {
                Label("Share code", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.primary)
            .accessibilityIdentifier("shareCode")
            Button("Copy code") {
                UIPasteboard.general.string = OnlineCode.display(gameCode)
                copied = true
                copies += 1
            }
            .buttonStyle(.secondary)
            .accessibilityIdentifier("copyCode")
            if copied {
                Text("Code copied")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Palette.sage600)
                    .accessibilityIdentifier("codeCopied")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(16)
        .cardSurface()
        .task(id: copies) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { copied = false }
        }
        // The phone stays awake while the code is on screen.
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }

        VStack(spacing: 6) {
            Label("Waiting for your friend", systemImage: "hourglass")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Palette.ink)
                .frame(minHeight: 44)
                .accessibilityIdentifier("waitingForFriend")
            // A rejoined game no longer knows its time control here.
            Text(entry == .create ? "\(timeControl.label) · \(kind.title) · Random sides" : "Random sides")
                .font(.footnote)
                .foregroundStyle(Palette.ink2)
        }
        .frame(maxWidth: .infinity)
        .padding(14)
        .cardSurface()

        note("The code works once, for 1 hour.")
        Button("Cancel", action: close)
            .buttonStyle(.secondary)
            .accessibilityIdentifier("cancelGame")
    }

    // MARK: - Join

    @ViewBuilder
    private var joinForm: some View {
        VStack(spacing: 16) {
            VStack(spacing: 12) {
                Text("Type the code your friend sent").font(Typo.section).foregroundStyle(Palette.sage900)
                TextField("XXXX-XXXX", text: $code)
                    .font(.system(size: 34, weight: .bold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Palette.ink)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .submitLabel(.join)
                    .focused($focused)
                    .onSubmit(submitJoin)
                    .frame(height: 76)
                    .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Palette.field))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(failure == nil ? Palette.goldRim : Palette.loss, lineWidth: 2))
                    .accessibilityLabel("Game code")
                    .accessibilityIdentifier("codeField")
                    .onChange(of: code) { _, typed in
                        // The text stays as typed: rewriting it under the keyboard loses characters.
                        // An edited code takes the old error away.
                        if OnlineCode.typed(typed) != OnlineCode.typed(submittedCode),
                           case .failed = session.phase { session.cancel() }
                    }
                if let failure, failure.action == .editCode {
                    Label(failure.message, systemImage: "exclamationmark.triangle")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Palette.loss)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.lossTint))
                        .accessibilityIdentifier("codeError")
                }
            }
            nameField
        }
        .padding(16)
        .cardSurface()
        primary(connecting ? "Joining…" : "Join",
                enabled: OnlineCode.isComplete(code) && !connecting && failure == nil, action: submitJoin)
            .accessibilityIdentifier("joinGame")
    }

    // MARK: - Rejoin and joined

    private var rejoining: some View {
        Label("Rejoining your match…", systemImage: "hourglass")
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(Palette.ink)
            .frame(maxWidth: .infinity)
            .padding(24)
            .cardSurface()
            .accessibilityIdentifier("rejoining")
    }

    // MARK: - Pieces

    private func note(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(Palette.ink2).multilineTextAlignment(.center)
    }

    private func primary(_ title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.primary)
            .disabled(!enabled)
            .saturation(enabled ? 1 : 0)
            .opacity(enabled ? 1 : 0.55)
    }

    // MARK: - Commands

    private func submitCreate() {
        focused = false
        saveName()
        session.create(name: store.profile.name, picture: store.profile.sharedPicture, timeControl: timeControl,
                       kind: kind)
    }

    private func saveName() {
        store.rename(name)
        name = store.profile.name
    }

    private func submitJoin() {
        guard OnlineCode.isComplete(code) else { return }
        focused = false
        code = OnlineCode.entry(code)
        submittedCode = code
        saveName()
        session.join(code: code, name: store.profile.name, picture: store.profile.sharedPicture)
    }

    private func retry() {
        switch entry {
        case .create: submitCreate()
        case .join: submitJoin()
        case .rejoin: session.rejoin()
        }
    }

    /// Back and Cancel. A match that is being played stays in the session, for the rejoin card.
    private func close() {
        if session.phase == .finished { leaveFinished() } else { session.cancel() }
        onClose()
    }

    private func leaveFinished() {
        OnlineMatch(session: session, entry: entry, controller: session.controller).leave(into: store)
    }
}

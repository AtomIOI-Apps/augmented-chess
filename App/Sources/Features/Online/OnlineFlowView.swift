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

    private var timeControl: TimeControl { store.profile.prefs.duel.onlineTimeControl }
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

    var body: some View {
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
        .onAppear {
            name = store.profile.prefs.duel.onlineName(profileName: store.profile.name)
            if entry == .rejoin { return session.rejoin() }
            // A game that ended while its screen was closed is not shown again.
            if case .failed = session.phase { session.cancel() }
            if session.phase == .finished { leaveFinished() }
        }
        .alert(alertCopy?.title ?? "", isPresented: Binding(get: { alertCopy != nil }, set: { _ in }),
               presenting: alertCopy) { copy in
            switch copy.action {
            case .tryAgain:
                Button("Try again") { retry() }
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
            joinedScreen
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
            nameField
        }
        .padding(16)
        .cardSurface()
        note("Sides are picked at random.")
        primary(connecting ? "Creating…" : "Create", enabled: !connecting, action: submitCreate)
            .accessibilityIdentifier("createOnline")
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Your name").font(Typo.section).foregroundStyle(Palette.sage900)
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
                .accessibilityLabel("Your name")
                .accessibilityIdentifier("onlineName")
                .onChange(of: name) { _, typed in
                    if typed.count > onlineNameLimit {
                        name = String(typed.prefix(onlineNameLimit))
                    } else if typed != store.profile.prefs.duel.onlineName(profileName: store.profile.name) {
                        store.updatePrefs { $0.duel.onlineName = typed }
                    }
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
            Text(entry == .create ? "\(timeControl.label) · Random sides" : "Random sides")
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
                        let clean = OnlineCode.entry(typed)
                        if clean != typed { code = clean }
                        // An edited code takes the old error away.
                        if clean != submittedCode, case .failed = session.phase { session.cancel() }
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

    @ViewBuilder
    private var joinedScreen: some View {
        if let setup = session.controller?.setup {
            let white = setup.humanColor == .white
            let friend = setup.opponentName
            VStack(spacing: 12) {
                Text("\(entry == .create ? "\(friend) joined" : entry == .join ? "You joined" : "Rejoined") · Friend Duel · \(setup.timeControl.label)")
                    .capsStyle()
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("friendJoined")
                player(friend, white: !white, hue: 0.08)
                Text("VS").font(Typo.section).foregroundStyle(Palette.goldDeep)
                player("\(setup.playerName) (you)", white: white, hue: 0.33)
                Text(session.phase == .finished ? "This match has ended." : "Starting when both boards are ready")
                    .font(.footnote)
                    .foregroundStyle(Palette.ink2)
            }
            .frame(maxWidth: .infinity)
            .padding(22)
            .cardSurface()
        }
    }

    private func player(_ name: String, white: Bool, hue: Double) -> some View {
        VStack(spacing: 4) {
            Avatar(content: .monogram(String(name.prefix(1)).uppercased(), hue: hue), size: 76)
            Text(name)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(white ? "White" : "Black").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink2)
            if session.phase != .finished {
                Text("Loading board…").font(.footnote).foregroundStyle(Palette.ink2)
            }
        }
        .accessibilityElement(children: .combine)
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
        session.create(name: name, timeControl: timeControl)
    }

    private func submitJoin() {
        guard OnlineCode.isComplete(code) else { return }
        focused = false
        submittedCode = code
        session.join(code: code, name: name)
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
        if let record = session.leave()?.recordedMatch { store.record(record) }
    }
}

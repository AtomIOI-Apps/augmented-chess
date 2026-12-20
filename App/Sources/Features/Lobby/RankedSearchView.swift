import SwiftUI
import AppCore
import ChessCore

/// Ranked: radar search (mockup 01) → opponent found (S2) → countdown → start.
struct RankedSearchView: View {
    let onStart: (MatchSetup) -> Void

    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.hapticsOn) private var hapticsOn
    @State private var opponent: BotProfile?
    @State private var countdown = 3
    @State private var searchStart = Date()
    @State private var foundPulse = 0

    var body: some View {
        ZStack {
            if let opponent {
                OpponentFoundView(opponent: opponent, profile: store.profile, countdown: countdown)
                    .transition(.asymmetric(insertion: .scale(scale: 0.92).combined(with: .opacity), removal: .opacity))
            } else {
                searching
                    .transition(.opacity.combined(with: .scale(scale: 1.06)))
            }
        }
        .sensoryFeedback(.success, trigger: foundPulse) { _, _ in hapticsOn }
        .task { await matchmake() }
    }

    private var searching: some View {
        VStack(spacing: 0) {
            MatchRadar()
                .frame(height: 380)
                .padding(.top, 4)
            Text("Finding Opponent\u{2026}")
                .font(.system(size: 25, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .accessibilityIdentifier("searching")
            TimelineView(.periodic(from: searchStart, by: 1)) { context in
                Text(Format.elapsed(seconds: Int(context.date.timeIntervalSince(searchStart))))
                    .font(.system(size: 50, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink)
                    .contentTransition(.numericText())
                    .animation(.snappy, value: Int(context.date.timeIntervalSince(searchStart)))
            }
            InfoChip(systemImage: "timer", text: "Time Control: \(TimeControl.ranked.longLabel) \u{2022} King Capture")
                .padding(.top, 14)
            Spacer(minLength: 12)
            Button { dismiss() } label: {
                Label("Cancel Search", systemImage: "xmark")
            }
            .buttonStyle(QuietButtonStyle())
            .padding(.bottom, 14)
        }
    }

    private func matchmake() async {
        searchStart = Date()
        do { try await Task.sleep(for: .seconds(2.6)) } catch { return }
        let bot = BotRoster.closest(to: store.profile.rating)
        withAnimation(.spring(response: 0.55, dampingFraction: 0.8)) { opponent = bot }
        foundPulse += 1
        do { try await Task.sleep(for: .seconds(1.6)) } catch { return }
        for n in [3, 2, 1] {
            withAnimation(.snappy) { countdown = n }
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
        }
        onStart(MatchSetup(mode: .ranked, opponent: bot, opponentName: bot.name, playerName: store.profile.name,
                           timeControl: .ranked, draftStyle: .classic, playedWhite: Bool.random(),
                           augmentsEnabled: AppFeatures.augmentDrafts))
    }
}

/// Concentric gold rings, a slow light sweep and expanding pulses around the knight medallion.
struct MatchRadar: View {
    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [Palette.sage400.opacity(0.58), Palette.sage400.opacity(0.16), .clear],
                                         center: .center, startRadius: 60, endRadius: 200))
                ForEach(0..<4, id: \.self) { i in
                    Circle()
                        .strokeBorder(LinearGradient(colors: [Palette.goldPale, Palette.gold.opacity(0.5), Palette.goldPale.opacity(0.3)],
                                                     startPoint: .topLeading, endPoint: .bottomTrailing),
                                      lineWidth: 1.3)
                        .frame(width: 186 + CGFloat(i) * 62, height: 186 + CGFloat(i) * 62)
                        .opacity(0.75 - Double(i) * 0.16)
                }
                ForEach(0..<3, id: \.self) { i in
                    let phase = (t / 2.6 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                    Circle()
                        .stroke(Palette.goldLight.opacity(0.55 * (1 - phase)), lineWidth: 1.6)
                        .frame(width: 170 + phase * 230, height: 170 + phase * 230)
                }
                Circle()
                    .fill(AngularGradient(colors: [Palette.goldPale.opacity(0), Palette.goldPale.opacity(0.28), Palette.goldPale.opacity(0)],
                                          center: .center, startAngle: .degrees(0), endAngle: .degrees(80)))
                    .frame(width: 370, height: 370)
                    .blur(radius: 16)
                    .rotationEffect(.degrees(t * 48))
                Image("knight-medallion")
                    .resizable()
                    .frame(width: 168, height: 168)
                    .shadow(color: Palette.goldDeep.opacity(0.3), radius: 14, y: 6)
                    .scaleEffect(1 + 0.018 * sin(t * 2.2))
            }
        }
        .accessibilityHidden(true)
    }
}

/// S2: the opponent, the VS flourish, the draft ladder and the countdown.
struct OpponentFoundView: View {
    let opponent: BotProfile
    let profile: PlayerProfile
    let countdown: Int
    @State private var appeared = false

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Text("Opponent Found").capsStyle(Palette.sage600).tracking(1.6)
                    .padding(.top, 18)
                    .accessibilityIdentifier("opponentFound")
                VStack(spacing: 8) {
                    Avatar(bot: opponent, size: 88, ring: 4, showLevel: true)
                        .padding(.bottom, 8)
                    Text(opponent.name).font(.system(size: 23, weight: .semibold)).foregroundStyle(Palette.ink)
                    HStack(spacing: 6) {
                        RankBadge(rank: opponent.rank, size: 20)
                        Text("\(opponent.rank.title) · \(Format.grouped(opponent.rating))").monospacedDigit()
                    }
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(Capsule().fill(Palette.goldTint))
                    .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
                    Text(opponent.persona)
                        .font(.system(size: 13.5))
                        .foregroundStyle(Palette.ink2)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Palette.card))
                        .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
                }
                .padding(.top, 14)
                .offset(y: appeared ? 0 : -24)
                .opacity(appeared ? 1 : 0)

                HStack(spacing: 14) {
                    Capsule().fill(LinearGradient(colors: [.clear, Palette.gold], startPoint: .leading, endPoint: .trailing)).frame(height: 1.5)
                    Text("VS").font(Typo.ceremony(40)).foregroundStyle(Gradients.goldText)
                        .scaleEffect(appeared ? 1 : 1.6)
                        .opacity(appeared ? 1 : 0)
                    Capsule().fill(LinearGradient(colors: [Palette.gold, .clear], startPoint: .leading, endPoint: .trailing)).frame(height: 1.5)
                }
                .padding(.horizontal, 50)
                .padding(.vertical, 6)

                HStack(spacing: 12) {
                    Avatar(profile: profile, size: 50, ring: 2.5)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(profile.name).font(.system(size: 18, weight: .semibold)).foregroundStyle(Palette.ink)
                        Text("\(profile.rank.title) · \(Format.grouped(profile.rating))")
                            .font(.subheadline).monospacedDigit().foregroundStyle(Palette.ink2)
                    }
                }
                .offset(y: appeared ? 0 : 24)
                .opacity(appeared ? 1 : 0)

                if AppFeatures.augmentDrafts {
                    DraftLadderCard(timeControl: .ranked, tiers: DraftStyle.classic.tiers)
                        .padding(.horizontal, 18)
                        .padding(.top, 22)
                }

                HStack(spacing: 14) {
                    CountdownRing(value: countdown)
                    Text("Starting\u{2026}").font(.system(size: 17)).foregroundStyle(Palette.ink2)
                }
                .padding(.top, 18)
                .padding(.bottom, 24)
            }
        }
        .scrollIndicators(.hidden)
        .onAppear {
            withAnimation(.spring(response: 0.6, dampingFraction: 0.78).delay(0.05)) { appeared = true }
        }
    }
}

/// "Silver → Gold → Prismatic" draft schedule.
struct DraftLadderCard: View {
    let timeControl: TimeControl
    let tiers: [AugmentTier]

    private let whens = ["Before move 1", "After turn 7", "After turn 14"]

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Label("\(timeControl.longLabel) · King Capture", systemImage: "timer")
                    .labelStyle(ButtonLabelStyle(iconColor: Palette.ink2))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Spacer()
                Text("Draft Ladder").capsStyle()
            }
            ZStack(alignment: .top) {
                Path { p in p.move(to: .zero); p.addLine(to: CGPoint(x: 1000, y: 0)) }
                    .stroke(Palette.goldRim, style: StrokeStyle(lineWidth: 1.6, dash: [5, 5]))
                    .frame(height: 1)
                    .padding(.horizontal, 56)
                    .padding(.top, 22)
                HStack(alignment: .top) {
                    ForEach(Array(tiers.enumerated()), id: \.offset) { i, tier in
                        VStack(spacing: 5) {
                            TierGem(tier: tier, size: 24)
                                .frame(width: 44, height: 44)
                                .background(Circle().fill(Color(hex: 0xFFFDF8)))
                                .overlay(Circle().strokeBorder(Palette.hairline, lineWidth: 1))
                                .shadow(color: Palette.shadow.opacity(0.1), radius: 5, y: 3)
                            Text(tier.description).font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.ink)
                            Text(whens[min(i, 2)]).font(.system(size: 12)).foregroundStyle(Palette.ink2)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .clipped()
        }
        .padding(16)
        .cardSurface()
    }
}

struct CountdownRing: View {
    let value: Int

    var body: some View {
        ZStack {
            Circle().stroke(Color(hex: 0xE5E0D3), lineWidth: 4)
            Circle()
                .trim(from: 0, to: CGFloat(value) / 3)
                .stroke(LinearGradient(colors: [Color(hex: 0x5E7B5C), Color(hex: 0x9BB48C)], startPoint: .leading, endPoint: .trailing),
                        style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeInOut(duration: 0.9), value: value)
            Text("\(value)")
                .font(Typo.display(28))
                .foregroundStyle(Palette.sage700)
                .contentTransition(.numericText(countsDown: true))
        }
        .frame(width: 62, height: 62)
    }
}

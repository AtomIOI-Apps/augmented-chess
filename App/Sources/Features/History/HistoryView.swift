import SwiftUI
import Charts
import AppCore
import ChessCore

/// History tab (S7): the player's numbers and matches, for all modes or one.
struct HistoryView: View {
    @Binding var tab: AppTab
    @Environment(AppStore.self) private var store
    @State private var filters = SwipeModel(HistoryFilter.shown, selection: .all)
    @State private var showsAllAugments = false
    @State private var searching = false
    @State private var query = ""
    @State private var reviewRecord: MatchRecord?
    @FocusState private var searchFocused: Bool

    enum HistoryFilter: String, CaseIterable, Hashable {
        case all, ranked, casual, duel
        var title: String { rawValue.capitalized }
        var mode: GameMode? {
            switch self {
            case .all: nil
            case .ranked: .ranked
            case .casual: .casual
            case .duel: .duel
            }
        }

        /// "All" plus one filter per playable mode.
        static var shown: [HistoryFilter] {
            allCases.filter { filter in filter.mode.map { GameMode.playable.contains($0) } ?? true }
        }
    }

    private func matchesQuery(_ m: MatchRecord) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return true }
        if m.opponentName.lowercased().contains(q) { return true }
        return m.playerAugments.contains { AugmentLibrary.info($0)?.name.lowercased().contains(q) == true }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topLeading) {
                    ScreenTitle(title: "History")
                        .frame(maxWidth: .infinity)
                    if !store.matches.isEmpty {
                        GlassIconButton(systemImage: searching ? "xmark" : "magnifyingglass") {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                                searching.toggle()
                                if !searching { query = "" }
                            }
                            searchFocused = searching
                        }
                        .padding(.top, 12)
                        .accessibilityLabel(searching ? "Close search" : "Search matches")
                    }
                }
                .padding(.bottom, 14)

                if searching {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Palette.ink3)
                        TextField("Search opponent or augment", text: $query)
                            .focused($searchFocused)
                            .submitLabel(.search)
                            .autocorrectionDisabled()
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                    .background(Capsule().fill(Palette.field))
                    .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
                    .padding(.bottom, 12)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                if store.matches.isEmpty {
                    EmptyHistory { tab = .play }
                } else {
                    PillSegmented(pages: filters) { $0.title }
                        .padding(.bottom, 14)
                    SwipePages(model: filters) { page($0) }
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .entrance(0)
        .swipes(through: filters)
        .rootScreen()
        .fullScreenCover(item: $reviewRecord) { record in
            GameReviewView(record: record, backButtonTitle: "Back to History", onClose: { reviewRecord = nil })
        }
    }

    /// The numbers and the matches of one filter.
    private func page(_ filter: HistoryFilter) -> some View {
        let now = store.now()
        let ofMode = store.matches.filter { filter.mode == nil || $0.mode == filter.mode }
        let shown = ofMode.filter(matchesQuery)
        let groups = dayGroups(Array(shown.prefix(Self.rowsAtOnce)), now: now)
        // Not lazy: a page that slides in from beside the screen has to be there already. Only what is
        // far below may come later.
        return VStack(alignment: .leading, spacing: 0) {
            // A search is after matches.
            if !searching, !ofMode.isEmpty {
                let stats = store.stats(for: filter.mode)
                CareerCard(stats: stats)
                if AppFeatures.augmentDrafts, !stats.chosenAugments.isEmpty {
                    ChosenAugmentsCard(augments: stats.chosenAugments, expanded: $showsAllAugments)
                        .padding(.top, 14)
                }
            }
            if shown.isEmpty {
                Text(ofMode.isEmpty ? "No \(filter.title.lowercased()) matches yet" : "No matches found")
                    .font(.headline)
                    .foregroundStyle(Palette.ink2)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 48)
            }
            ForEach(groups, id: \.title) { day($0, now: now) }
            if shown.count > Self.rowsAtOnce {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(dayGroups(Array(shown.dropFirst(Self.rowsAtOnce)), now: now), id: \.title) { group in
                        // The day may have begun above.
                        day(group, titled: group.title != groups.last?.title, now: now)
                    }
                }
            }
        }
    }

    private static let rowsAtOnce = 20

    @ViewBuilder
    private func day(_ group: DayGroup, titled: Bool = true, now: Date) -> some View {
        if titled {
            Text(group.title).capsStyle()
                .padding(.leading, 4)
                .padding(.top, 18)
                .padding(.bottom, 8)
        }
        ForEach(group.items) { m in
            Button { reviewRecord = m } label: {
                MatchRow(match: m, now: now, hasArchive: store.archive.has(m.id))
            }
            .buttonStyle(.pressable)
            .accessibilityIdentifier("historyRow-\(m.id.uuidString)")
            .padding(.bottom, 12)
        }
    }

    struct DayGroup {
        let title: String
        let items: [MatchRecord]
    }

    private func dayGroups(_ matches: [MatchRecord], now: Date) -> [DayGroup] {
        let cal = Calendar.current
        var groups: [DayGroup] = []
        var current: (Date, [MatchRecord])?
        for m in matches {
            let day = cal.startOfDay(for: m.date)
            if let c = current, c.0 == day {
                current = (day, c.1 + [m])
            } else {
                if let c = current { groups.append(DayGroup(title: title(for: c.0, now: now), items: c.1)) }
                current = (day, [m])
            }
        }
        if let c = current { groups.append(DayGroup(title: title(for: c.0, now: now), items: c.1)) }
        return groups
    }

    private func title(for day: Date, now: Date) -> String {
        let cal = Calendar.current
        if cal.isDate(day, inSameDayAs: now) { return "Today" }
        if let y = cal.date(byAdding: .day, value: -1, to: now), cal.isDate(day, inSameDayAs: y) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }
}

/// Record, win rate and streak; with Ranked on, also the peak and the 30-day rating line.
struct CareerCard: View {
    let stats: CareerStats

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 0) {
                column("Record", Text(stats.record))
                    .accessibilityLabel("Record: \(stats.wins) won, \(stats.losses) lost, \(stats.draws) drawn")
                divider
                column("Win Rate", Text(Format.percent(stats.winRate)))
                divider
                column("Best Streak", Text("\(stats.bestStreak) ") + Text(Image(systemName: "flame.fill")).font(.system(size: 15, weight: .medium)).foregroundStyle(Palette.gold).baselineOffset(1))
                if GameMode.rankedEnabled {
                    divider
                    column("Peak", Text(Format.grouped(stats.peakRating)))
                }
            }
            if GameMode.rankedEnabled, stats.ratingSeries.count >= 2 {
                RatingSparkline(points: stats.ratingSeries)
                    .frame(height: 58)
                HStack {
                    Text("Elo · last 30 days")
                    Spacer()
                    Text("Today")
                }
                .font(.system(size: 11.5))
                .foregroundStyle(Palette.ink2)
            }
        }
        .padding(16)
        .cardSurface()
    }

    private var divider: some View { Rectangle().fill(Palette.divider).frame(width: 1, height: 34) }

    private func column(_ title: String, _ value: Text) -> some View {
        VStack(spacing: 3) {
            Text(title).font(.system(size: 13)).foregroundStyle(Palette.ink2)
            value.font(.system(size: 21, weight: .semibold)).monospacedDigit().foregroundStyle(Palette.ink)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// The augments the player chose most, with how often they were chosen and won with.
struct ChosenAugmentsCard: View {
    let augments: [CareerStats.ChosenAugment]
    @Binding var expanded: Bool

    private static let short = 3

    var body: some View {
        let most = max(1, augments.first?.matches ?? 1)
        VStack(alignment: .leading, spacing: 12) {
            Text("Most Chosen Augments").font(Typo.section).foregroundStyle(Palette.sage900)
                .accessibilityAddTraits(.isHeader)
            ForEach(expanded ? augments : Array(augments.prefix(Self.short))) { chosen in
                if let info = AugmentLibrary.info(chosen.id) { row(info, chosen, most: most) }
            }
            if augments.count > Self.short {
                Button {
                    withAnimation(Motion.settle) { expanded.toggle() }
                } label: {
                    Text(expanded ? "Show fewer" : "Show all \(augments.count)")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Palette.sage700)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .padding(.vertical, -8)
                .accessibilityIdentifier("allChosenAugments")
            }
        }
        .padding(16)
        .cardSurface()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chosenAugments")
    }

    private func row(_ info: AugmentInfo, _ chosen: CareerStats.ChosenAugment, most: Int) -> some View {
        HStack(spacing: 12) {
            AugmentArt(info: info)
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(info.name).font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.ink)
                    Spacer(minLength: 8)
                    Text("\(chosen.matches)\u{00D7}").font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.ink)
                    Text("\(Format.percent(chosen.winRate)) won").font(.footnote).foregroundStyle(Palette.ink2)
                }
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                GeometryReader { g in
                    Capsule().fill(Palette.track)
                    Capsule().fill(Gradients.rating)
                        .frame(width: max(6, g.size.width * CGFloat(chosen.matches) / CGFloat(most)))
                }
                .frame(height: 6)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("\(info.name), chosen in \(chosen.matches) \(chosen.matches == 1 ? "match" : "matches"), \(Format.percent(chosen.winRate)) won")
    }
}

struct RatingSparkline: View {
    let points: [CareerStats.RatingPoint]
    @State private var drawn = false

    private var sampled: [Int] {
        let raw = points.map(\.rating)
        guard raw.count > 14 else { return raw }
        let target = 14
        return (0..<target).map { i in
            let pos = Double(i) * Double(raw.count - 1) / Double(target - 1)
            let lo = Int(pos.rounded(.down))
            let hi = min(raw.count - 1, lo + 1)
            let frac = pos - Double(lo)
            return Int((Double(raw[lo]) * (1 - frac) + Double(raw[hi]) * frac).rounded())
        }
    }

    var body: some View {
        let values = sampled
        let lo = (values.min() ?? 0) - 10
        let hi = (values.max() ?? 0) + 10
        Chart {
            ForEach(Array(values.enumerated()), id: \.offset) { i, rating in
                AreaMark(x: .value("Match", i), yStart: .value("Floor", lo), yEnd: .value("Elo", drawn ? rating : lo))
                    .foregroundStyle(LinearGradient(colors: [Palette.sage500.opacity(0.28), Palette.sage500.opacity(0)],
                                                    startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Match", i), y: .value("Elo", drawn ? rating : lo))
                    .foregroundStyle(Palette.sage600)
                    .lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
            }
            if let last = values.last {
                PointMark(x: .value("Match", values.count - 1), y: .value("Elo", drawn ? last : lo))
                    .symbolSize(64)
                    .foregroundStyle(Palette.goldLight)
            }
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartYScale(domain: lo...hi)
        .chartLegend(.hidden)
        .onAppear {
            withAnimation(.spring(response: 1.1, dampingFraction: 0.9).delay(0.1)) { drawn = true }
        }
        .accessibilityLabel("Elo over the last 30 days")
    }
}

/// One finished match.
struct MatchRow: View {
    let match: MatchRecord
    let now: Date
    var hasArchive: Bool = false

    var body: some View {
        HStack(spacing: 12) {
            ResultPill(result: match.result)
            HStack(spacing: 6) {
                Text("vs \(match.opponentName)").foregroundStyle(Palette.ink)
                if let d = match.rowRatingDelta {
                    Text(Format.signed(d)).foregroundStyle(d >= 0 ? Color(hex: 0x4C7A57) : Palette.loss).monospacedDigit()
                }
            }
            .font(.system(size: 17, weight: .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 5) {
                HStack(spacing: 4) {
                    ForEach(Array(match.stageTiers.enumerated()), id: \.offset) { _, t in TierGem(tier: t, size: 16) }
                }
                Text(match.rowMeta(now: now))
                    .font(.system(size: 12.5))
                    .foregroundStyle(Palette.ink2)
                    .lineLimit(1)
            }
            .fixedSize()
            if hasArchive {
                Image(systemName: "chevron.right")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Palette.ink2)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .cardSurface(radius: 20)
        .accessibilityElement(children: .combine)
    }
}

struct EmptyHistory: View {
    let play: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image("knight-medallion").resizable().frame(width: 120, height: 120).opacity(0.9)
            Text("No matches yet").font(Typo.title(24)).foregroundStyle(Palette.titleInk)
            Text(GameMode.rankedEnabled ? "Your games, drafts and rating show up here."
                 : "Your games and drafts show up here.")
                .font(.subheadline).foregroundStyle(Palette.ink2).multilineTextAlignment(.center)
            Button("Play a Match", action: play)
                .buttonStyle(.primary)
                .padding(.top, 8)
                .padding(.horizontal, 30)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 50)
    }
}

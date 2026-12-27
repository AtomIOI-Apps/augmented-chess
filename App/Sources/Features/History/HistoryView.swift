import SwiftUI
import Charts
import AppCore
import ChessCore

/// History tab (S7).
struct HistoryView: View {
    @Binding var tab: AppTab
    @Environment(AppStore.self) private var store
    @State private var filter: HistoryFilter = .all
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
        let stats = store.stats
        let now = store.now()
        let shown = store.matches.filter { (filter.mode == nil || $0.mode == filter.mode) && matchesQuery($0) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: []) {
                ZStack(alignment: .topTrailing) {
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
                        .padding(.top, 18)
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
                    CareerCard(stats: stats)
                    PillSegmented(options: HistoryFilter.shown, selection: $filter) { $0.title }
                        .padding(.top, 16)
                        .padding(.bottom, 4)

                    ForEach(dayGroups(shown, now: now), id: \.title) { group in
                        Text(group.title).capsStyle()
                            .padding(.leading, 4)
                            .padding(.top, 18)
                            .padding(.bottom, 8)
                        ForEach(group.items) { m in
                            Button { reviewRecord = m } label: {
                                MatchRow(match: m, now: now, hasArchive: store.archive.has(m.id))
                            }
                            .buttonStyle(.pressable)
                            .accessibilityIdentifier("historyRow-\(m.id.uuidString)")
                            .padding(.bottom, 12)
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 32)
            .animation(.spring(response: 0.4, dampingFraction: 0.86), value: filter)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .entrance(0)
        .rootScreen()
        .fullScreenCover(item: $reviewRecord) { record in
            GameReviewView(record: record, backButtonTitle: "Back to History", onClose: { reviewRecord = nil })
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

/// Record and streak; with Ranked on, also the peak and the 30-day rating line.
struct CareerCard: View {
    let stats: CareerStats

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 0) {
                column("Record", Text(stats.record))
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
        .frame(maxWidth: .infinity)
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

/// One finished match (Profile → Recent Matches, History).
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

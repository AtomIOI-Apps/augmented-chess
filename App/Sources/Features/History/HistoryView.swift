import SwiftUI
import Charts
import AppCore
import ChessCore

/// History tab (S7).
struct HistoryView: View {
    @Binding var tab: AppTab
    @Environment(AppStore.self) private var store
    @State private var filter: HistoryFilter = .all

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
    }

    var body: some View {
        let stats = store.stats
        let now = store.now()
        let shown = store.matches.filter { filter.mode == nil || $0.mode == filter.mode }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: []) {
                ScreenTitle(title: "History")
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 14)

                if store.matches.isEmpty {
                    EmptyHistory { tab = .play }
                } else {
                    CareerCard(stats: stats)
                    PillSegmented(options: HistoryFilter.allCases, selection: $filter) { $0.title }
                        .padding(.top, 16)
                        .padding(.bottom, 4)

                    ForEach(dayGroups(shown, now: now), id: \.title) { group in
                        Text(group.title).capsStyle()
                            .padding(.leading, 4)
                            .padding(.top, 18)
                            .padding(.bottom, 8)
                        ForEach(group.items) { m in
                            MatchRow(match: m, now: now)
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
        .rootScreen()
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

/// Record, streak, peak and the 30-day rating line.
struct CareerCard: View {
    let stats: CareerStats

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 0) {
                column("Record", Text(stats.record))
                divider
                column("Best Streak", Text("\(stats.bestStreak) ") + Text(Image(systemName: "flame.fill")).foregroundStyle(Color(hex: 0xE8A44A)))
                divider
                column("Peak", Text(Format.grouped(stats.peakRating)))
            }
            if stats.ratingSeries.count >= 2 {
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

    var body: some View {
        let lo = (points.map(\.rating).min() ?? 0) - 8
        let hi = (points.map(\.rating).max() ?? 0) + 8
        Chart {
            ForEach(Array(points.enumerated()), id: \.offset) { _, p in
                AreaMark(x: .value("Date", p.date), yStart: .value("Floor", lo), yEnd: .value("Elo", drawn ? p.rating : lo))
                    .foregroundStyle(LinearGradient(colors: [Palette.sage500.opacity(0.28), Palette.sage500.opacity(0)],
                                                    startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.catmullRom)
                LineMark(x: .value("Date", p.date), y: .value("Elo", drawn ? p.rating : lo))
                    .foregroundStyle(Palette.sage600)
                    .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.catmullRom)
            }
            if let last = points.last {
                PointMark(x: .value("Date", last.date), y: .value("Elo", drawn ? last.rating : lo))
                    .symbolSize(70)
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

    var body: some View {
        HStack(spacing: 12) {
            ResultPill(result: match.result)
            HStack(spacing: 6) {
                Text("vs \(match.opponentName)").foregroundStyle(Palette.ink)
                if let d = match.ratingDelta {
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
                Text(match.meta(now: now))
                    .font(.system(size: 12.5))
                    .foregroundStyle(Palette.ink2)
                    .lineLimit(1)
            }
            .fixedSize()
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
            Text("Your games, drafts and rating show up here.")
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

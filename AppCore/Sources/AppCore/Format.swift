import Foundation

/// User-facing number, time and delta formatting. Locale-independent on purpose so the
/// copy matches the design (commas, M:SS clocks) and is unit-testable.
public enum Format {
    /// 1438 → "1,438"; -1200 → "−1,200".
    public static func grouped(_ value: Int) -> String {
        let digits = String(value.magnitude)
        var out = ""
        for (i, ch) in digits.enumerated() {
            if i > 0, (digits.count - i) % 3 == 0 { out.append(",") }
            out.append(ch)
        }
        return value < 0 ? "\u{2212}" + out : out
    }

    /// Signed rating change as shown in match rows: "+18", "−12", "±0".
    public static func signed(_ delta: Int) -> String {
        if delta > 0 { return "+" + grouped(delta) }
        if delta < 0 { return grouped(delta) }
        return "±0"
    }

    /// Rating change chip on result screens: "↑ +18", "−12", "±0".
    public static func deltaChip(_ delta: Int) -> String {
        delta > 0 ? "\u{2191} " + signed(delta) : signed(delta)
    }

    /// Chess clock: 291_000 ms → "4:51"; 8_400 → "0:08"; one hour or more → "1:02:03".
    public static func clock(milliseconds ms: Int) -> String {
        let total = max(0, ms) / 1000
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        if h > 0 { return "\(h):" + pad2(m) + ":" + pad2(s) }
        return "\(m):" + pad2(s)
    }

    /// Elapsed seconds as a clock-style counter ("0:08").
    public static func elapsed(seconds: Int) -> String { clock(milliseconds: seconds * 1000) }

    /// Match length: 402 → "6m 42s"; 45 → "45s"; 3720 → "1h 2m".
    public static func duration(seconds: Int) -> String {
        let s = max(0, seconds)
        if s >= 3600 { return "\(s / 3600)h \((s % 3600) / 60)m" }
        if s >= 60 { return "\(s / 60)m " + pad2(s % 60) + "s" }
        return "\(s)s"
    }

    /// "now", "12m ago", "1h ago", "21h ago", "1d ago", "3w ago".
    public static func relative(_ date: Date, now: Date) -> String {
        let s = Int(now.timeIntervalSince(date))
        if s < 60 { return "now" }
        if s < 3600 { return "\(s / 60)m ago" }
        if s < 86_400 { return "\(s / 3600)h ago" }
        if s < 7 * 86_400 { return "\(s / 86_400)d ago" }
        return "\(s / (7 * 86_400))w ago"
    }

    /// 0.576 → "58%".
    public static func percent(_ fraction: Double) -> String {
        "\(Int((fraction * 100).rounded()))%"
    }

    /// "Turn" / "Turns".
    public static func turns(_ n: Int) -> String { n == 1 ? "1 Turn" : "\(n) Turns" }

    private static func pad2(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
}

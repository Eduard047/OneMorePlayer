import Foundation

public enum TimeFormat {
    /// «12:34» или «1:02:03». Отрицательное и не-число считаются нулём.
    public static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(min(seconds, 359_999))
        let h = total / 3600, m = total % 3600 / 60, s = total % 60
        if h > 0 { return "\(h):\(pad(m)):\(pad(s))" }
        return "\(m):\(pad(s))"
    }

    /// «+0:42 → 12:35» во время перемотки ведением.
    public static func scrub(delta: Double, target: Double) -> String {
        let sign = delta < 0 ? "−" : "+"
        return "\(sign)\(clock(abs(delta))) → \(clock(target))"
    }

    /// «+20 с» для серии касаний.
    public static func series(side: GestureSide, total: Int) -> String {
        (side == .right ? "+" : "−") + "\(total) с"
    }

    /// «1,25×», «2×».
    public static func speed(_ value: Double) -> String {
        var text = String(format: "%.2f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text.replacingOccurrences(of: ".", with: ",") + "×"
    }

    public static func fileSize(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "" }
        let value = Double(bytes)
        if value >= 1_000_000_000 { return decimal(value / 1_000_000_000) + " ГБ" }
        if value >= 1_000_000 { return decimal(value / 1_000_000) + " МБ" }
        return "\(max(1, Int(value / 1000))) КБ"
    }

    private static func decimal(_ v: Double) -> String {
        if v >= 100 { return "\(Int(v.rounded()))" }
        return String(format: "%.1f", v).replacingOccurrences(of: ".", with: ",")
    }

    private static func pad(_ v: Int) -> String {
        v < 10 ? "0\(v)" : "\(v)"
    }
}

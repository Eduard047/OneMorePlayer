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
        series(side: side, total: total, locale: russian)
    }

    /// То же на языке `locale`: «с» для русского и украинского, «s» для остальных.
    public static func series(side: GestureSide, total: Int, locale: Locale) -> String {
        (side == .right ? "+" : "−") + "\(total) " + (cyrillic(locale) ? "с" : "s")
    }

    /// «1,25×», «2×».
    public static func speed(_ value: Double) -> String {
        speed(value, locale: russian)
    }

    public static func speed(_ value: Double, locale: Locale) -> String {
        var text = String(format: "%.2f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text.replacingOccurrences(of: ".", with: locale.decimalSeparator ?? ".") + "×"
    }

    public static func fileSize(_ bytes: Int64) -> String {
        fileSize(bytes, locale: russian)
    }

    public static func fileSize(_ bytes: Int64, locale: Locale) -> String {
        guard bytes > 0 else { return "" }
        let value = Double(bytes)
        let units = cyrillic(locale) ? ["ГБ", "МБ", "КБ"] : ["GB", "MB", "KB"]
        if value >= 1_000_000_000 { return decimal(value / 1_000_000_000, locale) + " " + units[0] }
        if value >= 1_000_000 { return decimal(value / 1_000_000, locale) + " " + units[1] }
        return "\(max(1, Int(value / 1000))) " + units[2]
    }

    private static let russian = Locale(identifier: "ru_RU")

    private static func cyrillic(_ locale: Locale) -> Bool {
        locale.identifier.hasPrefix("ru") || locale.identifier.hasPrefix("uk")
    }

    private static func decimal(_ v: Double, _ locale: Locale) -> String {
        if v >= 100 { return "\(Int(v.rounded()))" }
        return String(format: "%.1f", v).replacingOccurrences(of: ".", with: locale.decimalSeparator ?? ".")
    }

    private static func pad(_ v: Int) -> String {
        v < 10 ? "0\(v)" : "\(v)"
    }
}

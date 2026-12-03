import Foundation

/// Numbers as the reports write them.
enum Format {
    /// Days to two places at most, for comparing without the noise of hours divided by a calendar's day.
    static func roundedDays(_ days: Double?) -> Int? { days.map { Int(($0 * 100).rounded()) } }

    /// "12d", "2.5d", "-3d".
    static func days(_ days: Double) -> String { number(days) + "d" }

    /// "+12d", "−3d", "0d": a movement, with its direction.
    static func signedDays(_ days: Double) -> String {
        let rounded = (days * 100).rounded() / 100
        if rounded == 0 { return "0d" }
        return (rounded > 0 ? "+" : "−") + number(abs(rounded)) + "d"
    }

    static func number(_ value: Double?) -> String {
        guard let value else { return "none" }
        let rounded = (value * 100).rounded() / 100
        if rounded == rounded.rounded() { return String(Int(rounded)) }
        var text = String(format: "%.2f", rounded)
        while text.hasSuffix("0") { text.removeLast() }
        return text
    }

    static func count(_ n: Int, _ one: String, _ many: String) -> String {
        "\(grouped(n)) \(n == 1 ? one : many)"
    }

    /// 66812 as "66,812".
    static func grouped(_ n: Int) -> String {
        let digits = String(abs(n))
        var out = ""
        for (i, c) in digits.enumerated() {
            if i > 0, (digits.count - i) % 3 == 0 { out.append(",") }
            out.append(c)
        }
        return (n < 0 ? "−" : "") + out
    }
}

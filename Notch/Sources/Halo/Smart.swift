import Foundation

struct Todo: Codable, Equatable, Identifiable {
    var id = UUID(), text: String
    var doneAt: Date? = nil
}

/// What the text box in the notch understands. Everything is worked out on this Mac.
enum Smart: Equatable {
    case timer(minutes: Double, label: String)
    case answer(Double)
    case todo(String)

    static func read(_ raw: String, now: Date = Date(), calendar: Calendar = .current, dots: Bool = Locale.current.groupingSeparator == ".") -> Smart? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let low = text.lowercased()
        func rest(_ matched: Substring) -> String { String(text.dropFirst(matched.count)).trimmingCharacters(in: .whitespaces) }

        // "1h30m essay", "25 min tea", "90s eggs"
        if let m = low.prefixMatch(of: #/(?:(\d{1,2})\s*h(?:ours?|rs?)?\s*)?(?:(\d{1,3}(?:\.\d+)?)\s*(m(?:in(?:ute)?s?)?|s(?:ec(?:ond)?s?)?)?)?(?=\s|$)/#), m.1 != nil || m.3 != nil {
            var minutes = (m.1.flatMap { Double($0) } ?? 0) * 60
            if let n = m.2.flatMap({ Double($0) }) { minutes += m.3?.hasPrefix("s") == true ? n / 60 : n }
            if minutes > 0, minutes <= 24 * 60 { return .timer(minutes: minutes, label: rest(m.0)) }
        }
        // "3:30pm call mum", "15.30 class", "9 am run"
        if let m = low.prefixMatch(of: #/(\d{1,2})(?:[:.](\d{2}))?\s*(am|pm)?(?=\s|$)/#), m.2 != nil || m.3 != nil,
           var hour = Int(m.1), let minute = Int(m.2 ?? "0"), minute < 60, hour < 24, m.3 == nil || (1...12).contains(hour) {
            if m.3 == "pm", hour < 12 { hour += 12 }
            if m.3 == "am", hour == 12 { hour = 0 }
            if let at = calendar.nextDate(after: now, matching: DateComponents(hour: hour, minute: minute, second: 0), matchingPolicy: .nextTime) {
                return .timer(minutes: at.timeIntervalSince(now) / 60, label: rest(m.0))
            }
        }
        if let n = Sum.solve(low, dots: dots) { return .answer(n) }
        return .todo(String(text.prefix(200)))
    }

    static func number(_ n: Double) -> String { n.formatted(.number.precision(.fractionLength(0...6))) }

    /// For the clipboard: no thousands separators, so it pastes into anything.
    static func plain(_ n: Double) -> String { n.formatted(.number.precision(.fractionLength(0...6)).grouping(.never)) }

    var hint: String {
        switch self {
        case .timer(let m, _): m >= 60 ? "Timer \(Int(m) / 60)h \(Int(m) % 60)m" : m < 1 ? "Timer \(Int((m * 60).rounded()))s" : "Timer \(Int(m.rounded())) min"
        case .answer(let n): "= " + Self.number(n)
        case .todo: "Add task"
        }
    }
}

/// Plain arithmetic: + - * / ^ ( ) and "15% of 240000". nil unless the whole text is a sum.
struct Sum {
    private var s: [Character], i = 0

    /// `dots`: this Mac writes 240.000,5 rather than 240,000.5.
    static func solve(_ text: String, dots: Bool = false) -> Double? {
        var t = text.replacing(#/%\s*of\b/#, with: "/100*").replacing("×", with: "*").replacing("÷", with: "/").replacing("x", with: "*")
        if dots { t = t.replacing(#/(\d)\.(?=\d{3}(?!\d))/#) { String($0.1) } }
        else { t = t.replacing(#/(\d),(?=\d{3}(?!\d))/#) { String($0.1) } }
        t = t.replacing(",", with: ".").filter { !$0.isWhitespace }
        if t.hasSuffix("=") { t.removeLast() }
        guard t.count <= 100, t.contains(where: { "+-*/^%".contains($0) }), t.allSatisfy({ $0.isASCII && ($0.isNumber || "+-*/^%().".contains($0)) }) else { return nil }
        var p = Sum(s: Array(t))
        guard let v = p.add(), p.i == p.s.count, v.isFinite else { return nil }
        return v
    }

    private mutating func eat(_ options: String) -> Character? {
        guard i < s.count, options.contains(s[i]) else { return nil }
        defer { i += 1 }
        return s[i]
    }
    private mutating func add() -> Double? {
        guard var v = mul() else { return nil }
        while let op = eat("+-") { guard let r = mul() else { return nil }; v = op == "+" ? v + r : v - r }
        return v
    }
    private mutating func mul() -> Double? {
        guard var v = sign() else { return nil }
        while let op = eat("*/") { guard let r = sign() else { return nil }; v = op == "*" ? v * r : v / r }
        return v
    }
    private mutating func sign() -> Double? { eat("-") != nil ? sign().map { -$0 } : power() }
    private mutating func power() -> Double? {
        guard let v = atom() else { return nil }
        return eat("^") != nil ? sign().map { pow(v, $0) } : v
    }
    private mutating func atom() -> Double? {
        var v: Double
        if eat("(") != nil {
            guard let inside = add(), eat(")") != nil else { return nil }
            v = inside
        } else {
            let from = i
            while eat("0123456789.") != nil {}
            guard let n = Double(String(s[from..<i])) else { return nil }
            v = n
        }
        while eat("%") != nil { v /= 100 }
        return v
    }
}

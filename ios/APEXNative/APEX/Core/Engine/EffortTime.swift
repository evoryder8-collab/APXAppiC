import Foundation

/// Time as a person says it: "45 s", "30 min", "1:30 min". Every stored value stays in seconds.
enum EffortTime {
    static func text(_ seconds: Int) -> String {
        let seconds = max(0, seconds)
        if seconds < 60 { return "\(seconds) s" }
        return seconds % 60 == 0 ? "\(seconds / 60) min" : String(format: "%d:%02d min", seconds / 60, seconds % 60)
    }

    @MainActor
    static func text(_ seconds: Int, language: LanguageState) -> String {
        let seconds = max(0, seconds)
        if seconds < 60 { return language.format("%d s", seconds) }
        return seconds % 60 == 0
            ? language.format("%d min", seconds / 60)
            : language.format("%d:%02d min", seconds / 60, seconds % 60)
    }

    /// A target planned in seconds that nobody would say in seconds: 180 is "3 min". A range such as 60 to 90
    /// seconds, and anything under a minute, already reads right.
    @MainActor
    static func planned(_ exercise: Exercise, language: LanguageState) -> String? {
        let low = min(exercise.repMin, exercise.repMax), high = max(exercise.repMin, exercise.repMax)
        guard exercise.repUnit == "seconds", low >= 60 else { return nil }
        if low == high { return text(low, language: language) }
        guard low % 60 == 0, high % 60 == 0 else { return nil }
        return language.format("%d-%d min", low / 60, high / 60)
    }

    /// Reads back what `text` wrote, with the word behind it: "1:30 min recovery" is 90 and "recovery".
    static func read(_ fact: String) -> (seconds: Int, kind: String)? {
        guard let match = fact.wholeMatch(of: /(\d+)(?::(\d\d))? (s|min)(?: (\w+))?/), let first = Int(match.1) else { return nil }
        let seconds = match.3 == "min" ? first * 60 + (match.2.flatMap { Int($0) } ?? 0) : first
        return (seconds, match.4.map(String.init) ?? "")
    }

    /// The two boxes of the time field as one time. "30" and nothing is half an hour, nothing and "90" is 1:30 min.
    static func typed(minutes: String, seconds: String) -> NumericFactDraft.Resolution {
        if minutes.isEmpty, seconds.isEmpty { return .clear }
        guard let min = minutes.isEmpty ? 0 : Int(typed: minutes), let sec = seconds.isEmpty ? 0 : Int(typed: seconds),
              (0...100_000).contains(min), (0...1_000_000).contains(sec) else { return .incomplete }
        return .value(Double(min * 60 + sec))
    }

    /// One press of plus or minus: a hold moves by 5 seconds, a few minutes by half a minute, a walk by 5 minutes.
    static func stepped(_ seconds: Int?, up: Bool, long: Bool) -> Int {
        guard let seconds, seconds > 0 else { return long ? 600 : 30 }
        let near = up ? seconds : seconds - 1
        let step = near < 120 ? 5 : near < 600 ? 30 : 300
        return up ? (near / step + 1) * step : max(5, near / step * step)
    }
}

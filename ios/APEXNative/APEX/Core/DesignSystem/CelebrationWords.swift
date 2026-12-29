import SwiftUI

/// What a moment says: the same words and numbers on the card, in the big moment and on the picture to share.
@MainActor struct CelebrationWords {
    enum Emblem { case medal(SkillMedals.Level, String?), rank(Int) }

    struct Face {
        var emblem: Emblem?
        var symbol = "checkmark"
        var figure: String?
        /// The figure as it is said aloud, where that differs.
        var spoken: String?
        let title: String
        var detail: String?
    }

    let moment: Celebration.Moment
    let language: LanguageState

    var main: Face {
        guard let first = moment.events.first else { return Face(title: "") }
        var face = face(first)
        if case .firstWorkout = first, let workout = moment.events.first(where: \.isWorkout) {
            let own = self.face(workout)
            face.figure = own.figure
            face.spoken = own.spoken
        }
        return face
    }

    /// Nothing the main object says already: a first workout shows the workout's own number.
    var others: [Face] {
        let isFirst = if case .firstWorkout = moment.events.first { true } else { false }
        return moment.events.dropFirst().filter { !(isFirst && $0.isWorkout) }.map(face)
    }

    var sentence: String {
        var parts = ([main] + others.prefix(3)).map { face in
            [face.title, face.spoken ?? face.figure, face.detail].compactMap { $0 }.joined(separator: ", ")
        }
        if others.count > 3 { parts.append(language.format("and %d more", others.count - 3)) }
        return parts.joined(separator: ". ") + "."
    }

    private func face(_ event: Celebration.Event) -> Face {
        switch event {
        case .firstWorkout:
            return Face(title: language.text("First workout"))
        case .rank(let track, let tier):
            let name = ExerciseRanks.rankNames.indices.contains(tier - 1) ? language.text(ExerciseRanks.rankNames[tier - 1]) : ""
            return Face(emblem: .rank(tier), title: name, detail: "\(language.text("Rank up")): \(rankMovementName(track, language))")
        case .chapter(let number):
            return Face(emblem: .medal(.gold, nil), title: language.format("Chapter %d complete", number),
                        detail: number == 1 && !SkillMedals.chapterTwo.isEmpty ? language.text("Chapter 2 unlocked") : nil)
        case .fullWeek(_, let trained):
            let days = trained.count(where: \.self)
            return Face(symbol: "calendar", figure: language.format("%d of %d", days, days), title: language.text("Full week"))
        case .medal(let movement, let level):
            let drill = (SkillMedals.drills + SkillMedals.chapterTwo).first { $0.movementID == movement }
            return Face(emblem: .medal(level, movement), title: language.text(level.medalName), detail: language.text(drill?.name ?? movement))
        case .newBest(let exercise, let kg, let reps, _):
            let times = reps.map { " × \($0)" } ?? ""
            let repetitions = reps.map { ", " + language.count($0, one: "1 rep", many: "%d reps") } ?? ""
            return Face(symbol: "trophy.fill", figure: language.decimal(NumericFactDraft.display((kg * 100).rounded() / 100)) + " kg" + times,
                        spoken: kilograms(kg) + repetitions, title: language.text("New personal record"), detail: language.text(exercise))
        case .workout(_, let figure):
            var face = Face(title: language.text("Workout saved"))
            switch figure {
            case .volume(let kg):
                face.figure = WorkoutReceipt.kilograms(kg)
                face.spoken = kilograms(kg.rounded())
            case .sets(let sets):
                face.figure = "\(sets) " + language.language.locale.noun(language.text(sets == 1 ? "set" : "sets"), after: "\(sets)")
            case .none: break
            }
            return face
        case .day(_, let steps):
            return Face(figure: language.format("%d of %d", steps, steps), title: language.text("Routine complete"))
        }
    }

    private func kilograms(_ kg: Double) -> String {
        Measurement(value: kg, unit: UnitMass.kilograms).formatted(
            .measurement(width: .wide, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0...2)))
                .locale(language.language.locale))
    }

    /// The digits are large, the words between them small. A line may break between the two, never inside one.
    static func number(_ figure: String, size: CGFloat, font: (CGFloat) -> Font = { APEXFont.display($0) }) -> Text {
        let parts = figure.split(separator: " ")
        let isDigits = parts.map { $0.contains(where: \.isNumber) }
        let large = isDigits.filter { $0 }.count > 1 ? size * 0.76 : size
        let small = max(large * 0.42, 19)
        var text = AttributedString()
        for (index, part) in parts.enumerated() {
            if index > 0 {
                var gap = AttributedString(parts[index - 1] == "×" ? "\u{00A0}" : " ")
                gap.font = font(small)
                text += gap
            }
            var piece = AttributedString(String(part))
            piece.font = font(isDigits[index] ? large : small)
            text += piece
        }
        return Text(text)
    }
}

private extension Celebration.Event {
    var isWorkout: Bool { if case .workout = self { true } else { false } }
}

/// What else a save earned, under the main thing: three lines at most.
struct CelebrationLines: View {
    @Environment(\.dynamicTypeSize) private var textSize
    let words: CelebrationWords
    let quiet: Color
    let shown: Bool
    /// The fade of the line in this place.
    let animation: (Int) -> Animation

    var body: some View {
        let others = words.others
        let lines = Array(others.prefix(3))
        let more = others.count - lines.count
        VStack(alignment: .leading, spacing: textSize.isAccessibilitySize ? 30 : 16) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, face in
                line(face).modifier(FadesIn(shown: shown, animation: animation(index)))
            }
            if more > 0 {
                Text(words.language.format("and %d more", more))
                    .font(APEXFont.body(14, weight: .semibold, cap: 34))
                    .foregroundStyle(quiet)
                    .padding(.leading, textSize.isAccessibilitySize ? 0 : 46)
                    .modifier(FadesIn(shown: shown, animation: animation(lines.count)))
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// With its number at the end of the line, or under the title where both do not fit.
    private func line(_ face: CelebrationWords.Face) -> some View {
        StackingRow(spacing: textSize.isAccessibilitySize ? 6 : 14) {
            Group {
                let size: CGFloat = textSize.isAccessibilitySize ? 48 : 32
                switch face.emblem {
                case .medal(let level, let movement): MedalDisc(level: level, size: size, movementID: movement)
                case .rank(let tier): RankBadge(tier: tier, size: size * 0.92)
                case nil: Image(systemName: face.symbol).font(APEXFont.body(18, weight: .semibold, cap: 32))
                }
            }
            .frame(minWidth: textSize.isAccessibilitySize ? nil : 32)
            VStack(alignment: .leading, spacing: 2) {
                let title = Text(face.title).font(APEXFont.body(16, weight: .bold, cap: 36))
                if let figure = face.figure {
                    let number = Text(figure).font(APEXFont.display(17, cap: 36))
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) {
                            title
                            Spacer(minLength: 0)
                            number
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            title
                            number
                        }
                    }
                } else {
                    title
                }
                if let detail = face.detail {
                    Text(detail).font(APEXFont.body(14, weight: .medium, cap: 34)).foregroundStyle(quiet)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

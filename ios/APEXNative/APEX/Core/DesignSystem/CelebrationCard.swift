import SwiftUI

/// The moment after a save: the person's own number on one lit card, and what else the save earned under it.
/// It plays once, when it appears. A page that is already open inserts it inside `withAnimation(APEXMotion.calm)`:
/// it fades in where it stands.
struct CelebrationCard: View {
    @State private var language = LanguageState.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var landed = false
    @State private var skipped = false
    @State private var taps = 0
    let moment: Celebration.Moment
    var style = Style.dark

    /// Light glass where the card stands among the light cards of the Simple page.
    enum Style { case dark, light }

    var body: some View {
        content
            // Built anew when the person taps, so whatever was still moving is done in that instant.
            .id(skipped)
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity)
            .clipShape(.rect(cornerRadius: 28, style: .continuous))
            .background { glass }
            .contentShape(.rect(cornerRadius: 28))
            .onTapGesture {
                skipped = true
                tapHand()
            }
            .transition(.opacity)
            .sensoryFeedback(trigger: taps) { _, _ in isBest ? .impact(weight: .heavy) : .success }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(sentence)
            .accessibilityIdentifier("celebration")
            .task { await play() }
    }

    // MARK: - Motion

    /// Every part carries its own place in the two seconds, so one change starts them all.
    private func play() async {
        guard !landed else { return }
        landed = true
        do { try await Task.sleep(for: .seconds(reduceMotion ? 0.2 : Self.rest + 0.45)) } catch { return }
        tapHand()
        // After the page's own announcement, which would cut this one off.
        var spoken = AttributedString(sentence)
        spoken.accessibilitySpeechAnnouncementPriority = .high
        AccessibilityNotification.Announcement(spoken).post()
    }

    /// The cover that holds the card needs this long to come to rest.
    private static let rest = 0.35

    private func arrives(_ animation: Animation, at second: Double) -> Animation {
        reduceMotion ? APEXMotion.calm : animation.delay(Self.rest + second)
    }

    /// One signal for the whole card, as the number lands. A new best is felt as two firm taps.
    private func tapHand() {
        guard taps == 0 else { return }
        taps = 1
        guard isBest else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            taps = 2
        }
    }

    private var isBest: Bool {
        if case .newBest = moment.events.first { true } else { false }
    }

    // MARK: - Glass

    private var ink: Color { style == .dark ? .white : APEXColor.ink }
    private var quiet: Color { style == .dark ? .white.opacity(0.74) : APEXColor.secondaryInk }

    /// The one colour of the light: the metal, the rank's own, warm for a record, and the teal of training.
    private var glow: Color {
        switch moment.events.first {
        case .medal(_, let level): level.metal.mid
        case .chapter: SkillMedals.Level.gold.metal.mid
        case .rank(_, let tier): RankBadge.tint(tier)
        case .newBest: Color(red: 1, green: 0.42, blue: 0.07)
        case .day: APEXColor.green
        default: APEXColor.teal
        }
    }

    /// It stands still from the first frame, and it is made of gradients only, so an old phone draws it once.
    @ViewBuilder private var glass: some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        if style == .dark {
            shape.fill(Color(red: 0.03, green: 0.03, blue: 0.055))
                .overlay { glow.opacity(0.09) }
                // The lamp stands behind the object and thins out softly past every edge.
                .overlay(alignment: .top) {
                    EllipticalGradient(stops: [.init(color: glow.opacity(0.8), location: 0), .init(color: glow.opacity(0.46), location: 0.32),
                                               .init(color: glow.opacity(0.13), location: 0.68), .init(color: .clear, location: 1)])
                        .frame(height: 300)
                        .padding(.horizontal, -40)
                        .offset(y: -66)
                }
                // The pane itself catches the light of the room on its upper edge.
                .overlay(alignment: .top) {
                    LinearGradient(colors: [.white.opacity(0.1), .clear], startPoint: .top, endPoint: .bottom).frame(height: 90)
                }
                .clipShape(shape)
                .overlay {
                    shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.5), .white.opacity(0.06), glow.opacity(0.35)],
                                                      startPoint: .top, endPoint: .bottom), lineWidth: 1)
                }
                .shadow(color: glow.opacity(0.32), radius: 26, y: 14)
        } else {
            shape.fill(.ultraThinMaterial.opacity(0.94))
                .overlay { shape.strokeBorder(.white.opacity(0.82), lineWidth: 1) }
                .shadow(color: .black.opacity(0.07), radius: 24, y: 12)
        }
    }

    // MARK: - Content

    private var content: some View {
        let lines = Array(others.prefix(3))
        let more = others.count - lines.count
        return VStack(spacing: 0) {
            hero(main).padding(20)
            if !lines.isEmpty {
                VStack(alignment: .leading, spacing: textSize.isAccessibilitySize ? 30 : 16) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, face in
                        line(face).modifier(FadesIn(shown: landed, animation: arrives(APEXMotion.calm, at: 0.88 + Double(index) * 0.08)))
                    }
                    if more > 0 {
                        Text(language.format("and %d more", more))
                            .font(APEXFont.body(14, weight: .semibold, cap: 34))
                            .foregroundStyle(quiet)
                            .padding(.leading, textSize.isAccessibilitySize ? 0 : 46)
                            .modifier(FadesIn(shown: landed, animation: arrives(APEXMotion.calm, at: 0.88 + Double(lines.count) * 0.08)))
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background { shelf }
            }
        }
    }

    /// The pane the lines stand on. Its upper edge catches the light of the object above it.
    private var shelf: some View {
        Color.white.opacity(style == .dark ? 0.05 : 0.38)
            .overlay(alignment: .top) {
                LinearGradient(colors: [.clear, .white.opacity(style == .dark ? 0.3 : 0.9), .clear], startPoint: .leading, endPoint: .trailing).frame(height: 1)
            }
    }

    /// Centred like an object on a stage in dark glass, beside its tick among the light cards.
    @ViewBuilder private func hero(_ face: Face) -> some View {
        if style == .dark {
            VStack(spacing: 10) {
                if let emblem = face.emblem ?? (face.figure == nil ? .tick : nil) { gleams(emblem, size: 116) }
                if let figure = face.figure { lightsUp(number(figure, size: 76)) }
                words(face, alignment: .center)
            }
            .multilineTextAlignment(.center)
            .padding(.top, 6)
        } else {
            StackingRow(spacing: 16) {
                emblem(face.emblem ?? .tick, size: 56)
                VStack(alignment: .leading, spacing: 2) {
                    if let figure = face.figure { lightsUp(number(figure, size: 44)) }
                    words(face, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func words(_ face: Face, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 4) {
            Text(face.title).font(APEXFont.display(24, cap: 36))
            if let detail = face.detail {
                Text(detail).font(APEXFont.body(16, weight: .medium, cap: 34)).foregroundStyle(quiet)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .modifier(FadesIn(shown: landed, animation: arrives(APEXMotion.calm, at: 0.8)))
    }

    /// What else was earned, with its number at the end of the line, or under the title where both do not fit.
    private func line(_ face: Face) -> some View {
        StackingRow(spacing: textSize.isAccessibilitySize ? 6 : 14) {
            Group {
                if let emblem = face.emblem {
                    self.emblem(emblem, size: textSize.isAccessibilitySize ? 48 : 32)
                } else {
                    Image(systemName: face.symbol).font(APEXFont.body(18, weight: .semibold, cap: 32))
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

    /// The digits are large, the words between them small. A line may break between the two, never inside one.
    private func number(_ figure: String, size: CGFloat) -> Text {
        let parts = figure.split(separator: " ")
        let isDigits = parts.map { $0.contains(where: \.isNumber) }
        let large = isDigits.filter { $0 }.count > 1 ? size * 0.76 : size
        let small = max(large * 0.42, 19)
        var text = AttributedString()
        for (index, part) in parts.enumerated() {
            if index > 0 {
                var gap = AttributedString(parts[index - 1] == "×" ? "\u{00A0}" : " ")
                gap.font = APEXFont.display(small)
                text += gap
            }
            var piece = AttributedString(String(part))
            piece.font = APEXFont.display(isDigits[index] ? large : small)
            text += piece
        }
        return Text(text)
    }

    @ViewBuilder private func emblem(_ emblem: Face.Emblem, size: CGFloat) -> some View {
        switch emblem {
        case .medal(let level, let movement): MedalDisc(level: level, size: size, movementID: movement)
        case .rank(let tier): RankBadge(tier: tier, size: size * 0.92)
        case .tick: DrawnTick(isOn: landed, tint: APEXColor.green, size: size * 0.72)
        }
    }

    /// One pass of light lights the digits up. They are readable before it and pure afterwards.
    private func lightsUp(_ number: Text) -> some View {
        lands(number.opacity(0.62), under: number, light: [.init(color: ink, location: 0.3), .init(color: glow, location: 0.75),
                                                           .init(color: .clear, location: 1)])
    }

    /// One pass of light crosses the metal, and only the metal: the object's own glow would catch it as a square.
    private func gleams(_ emblem: Face.Emblem, size: CGFloat) -> some View {
        let metal = if case .rank = emblem { AnyShape(Crest()) } else { AnyShape(Circle()) }
        return lands(self.emblem(emblem, size: size), under: metal, light: [.init(color: .clear, location: 0), .init(color: .white.opacity(0.75), location: 0.5),
                                             .init(color: .clear, location: 1)])
    }

    /// Comes forward into its place and settles once. The light stays inside the shape.
    private func lands(_ object: some View, under shape: some View, light: [Gradient.Stop]) -> some View {
        let lit = landed || reduceMotion
        return object
            .overlay {
                LinearGradient(stops: light, startPoint: UnitPoint(x: lit ? 1.3 : -0.8, y: 0.4),
                               endPoint: UnitPoint(x: lit ? 1.8 : -0.3, y: 0.6))
                    .animation(arrives(APEXMotion.gleam, at: 0.55), value: landed)
                    .mask { shape }
            }
            .scaleEffect(lit ? 1 : 0.86)
            .opacity(landed ? 1 : 0)
            .animation(arrives(APEXMotion.land, at: 0), value: landed)
    }

    // MARK: - Words

    private struct Face {
        enum Emblem { case medal(SkillMedals.Level, String?), rank(Int), tick }
        var emblem: Emblem?
        var symbol = "checkmark"
        var figure: String?
        /// The figure as it is said aloud, where that differs.
        var spoken: String?
        let title: String
        var detail: String?
    }

    private var main: Face {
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
    private var others: [Face] {
        let isFirst = if case .firstWorkout = moment.events.first { true } else { false }
        return moment.events.dropFirst().filter { !(isFirst && $0.isWorkout) }.map(face)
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
        case .fullWeek(_, let done, let planned):
            return Face(symbol: "calendar", figure: language.format("%d of %d", done, planned), title: language.text("Full week"))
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
            return Face(emblem: style == .light ? .tick : nil, figure: language.format("%d of %d", steps, steps), title: language.text("Routine complete"))
        }
    }

    private func kilograms(_ kg: Double) -> String {
        Measurement(value: kg, unit: UnitMass.kilograms).formatted(
            .measurement(width: .wide, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0...2)))
                .locale(language.language.locale))
    }

    private var sentence: String {
        var parts = ([main] + others.prefix(3)).map { face in
            [face.title, face.spoken ?? face.figure, face.detail].compactMap { $0 }.joined(separator: ", ")
        }
        if others.count > 3 { parts.append(language.format("and %d more", others.count - 3)) }
        return parts.joined(separator: ". ") + "."
    }
}

private struct FadesIn: ViewModifier {
    let shown: Bool
    let animation: Animation

    func body(content: Content) -> some View {
        content.opacity(shown ? 1 : 0).animation(animation, value: shown)
    }
}

private extension Celebration.Event {
    var isWorkout: Bool { if case .workout = self { true } else { false } }
}

import SwiftUI

extension ExerciseRanks.Standing {
    @MainActor func amount(_ n: Int, _ language: LanguageState) -> String {
        if track.days { return n == 1 ? language.text("1 day") : language.format("%d days", n) }
        return n == 1 ? language.text("1 rep") : language.format("%d reps", n)
    }

    @MainActor func progress(_ language: LanguageState) -> String {
        guard tier < track.goals.count else { return amount(value, language) + " · " + language.text("Top rank") }
        return "\(value) / " + amount(track.goals[tier], language)
    }
}

let rankMint = Color(red: 0.43, green: 0.97, blue: 0.84)
let rankBase = Color(red: 0.055, green: 0.045, blue: 0.115)

private struct Crest: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let w = rect.width, h = rect.height
        p.move(to: CGPoint(x: w / 2, y: 0))
        for point in [(0.94,0.15),(0.9,0.64),(0.5,1),(0.1,0.64),(0.06,0.15)] {
            p.addLine(to: CGPoint(x: w * point.0, y: h * point.1))
        }
        p.closeSubpath()
        return p
    }
}

struct RankBadge: View {
    let tier: Int
    var size: CGFloat = 56
    static func tint(_ tier: Int) -> Color {
        [Color.gray, .cyan, rankMint, Color(red: 0.54, green: 0.75, blue: 1),
         Color(red: 0.78, green: 0.64, blue: 1), .pink, .orange, .yellow][tier]
    }

    var body: some View {
        let tint = Self.tint(tier)
        ZStack {
            Crest().fill(LinearGradient(colors: [.white, tint, tint.opacity(0.35), tint],
                                        startPoint: .topLeading, endPoint: .bottomTrailing))
            Crest().fill(rankBase).scaleEffect(0.88)
            Crest().fill(LinearGradient(colors: [tint.opacity(0.7), tint.opacity(0.08)],
                                        startPoint: .topTrailing, endPoint: .bottomLeading)).scaleEffect(0.81)
            Text(["–","Ⅰ","Ⅱ","Ⅲ","Ⅳ","Ⅴ","Ⅵ","Ⅶ"][tier])
                .font(.system(size: size * 0.35, weight: .black, design: .rounded))
                .offset(y: -size * 0.05)
        }
        .frame(width: size, height: size * 1.09)
        .shadow(color: tint.opacity(0.26), radius: size * 0.19)
        .accessibilityHidden(true)
    }
}

struct ExerciseRanksCard: View {
    let summary: ExerciseRanks.Summary
    @State private var language = LanguageState.shared
    @State private var selection: String?
    @State private var showMix = false
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let stacked = textSize.isAccessibilitySize
        VStack(alignment: .leading, spacing: 18) {
            Text(language.text("Exercise ranks")).font(APEXFont.display(27))
            ForEach(summary.ranks) { row in
                Button { selection = row.id } label: {
                    StackingRow(spacing: 14) {
                        HStack {
                            RankBadge(tier: row.tier)
                            if stacked { Spacer(); rankChevron }
                        }
                        VStack(alignment: .leading, spacing: 7) {
                            Text(language.text(row.track.name)).font(APEXFont.display(20))
                            ViewThatFits(in: .horizontal) {
                                HStack { rank(row); Spacer(minLength: 6); progress(row) }
                                VStack(alignment: .leading, spacing: 4) { rank(row); progress(row) }
                            }
                            HStack(spacing: 4) {
                                ForEach(ExerciseRanks.rankNames.indices, id: \.self) { i in
                                    Capsule().fill(i < row.tier ? RankBadge.tint(row.tier) : .white.opacity(0.16))
                                        .frame(height: 5)
                                }
                            }
                        }
                        if !stacked { rankChevron }
                    }
                    .contentShape(.rect)
                }
                .accessibilityIdentifier("ranks." + row.id)
            }
            if let focus = summary.mix.first {
                Divider().overlay(.white.opacity(0.2))
                let pose = Group {
                    if let image = GuidedArtwork.challengePose(focus.id) {
                        Image(uiImage: image).resizable().scaledToFit().padding(3)
                            .frame(width: 60, height: 78)
                            .background(rankMint.opacity(0.88), in: .rect(cornerRadius: 16))
                            .accessibilityHidden(true)
                    }
                }
                let words = VStack(alignment: .leading, spacing: 5) {
                    WholeWordText(text: language.text("Training mix")).font(APEXFont.body(14, weight: .bold, cap: 38)).foregroundStyle(rankMint)
                    WholeWordText(text: language.text(focus.area.name)).font(APEXFont.display(20, cap: 36))
                    WholeWordText(text: rankMovementName(focus.id, language)).font(APEXFont.body(15, weight: .semibold, cap: 44))
                }
                let arrow = Image(systemName: "arrow.up.right").foregroundStyle(rankMint)
                Button { showMix = true } label: {
                    // The words take the whole width where one of them would break beside the picture.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 14) { pose; words; Spacer(minLength: 0); arrow }
                        VStack(alignment: .leading, spacing: 10) {
                            HStack { pose; Spacer(); arrow }
                            words
                        }
                    }
                    .contentShape(.rect)
                }
                .accessibilityIdentifier("ranks.mix")
            }
        }
        .padding(22)
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .background(MedalGlass(glow: rankMint, cornerRadius: 34))
        .sheet(isPresented: $showMix) {
            RankSheet(title: language.text("Training mix")) { MixDetail(mix: summary.mix) }
        }
        .sheet(isPresented: Binding(get: { selection != nil }, set: { if !$0 { selection = nil } })) {
            if let row = summary.ranks.first(where: { $0.id == selection }) {
                RankSheet(title: language.text(row.track.name)) { RankDetail(row: row) }
            }
        }
    }

    private var rankChevron: some View {
        Image(systemName: "chevron.right").foregroundStyle(.white.opacity(0.65))
    }

    private func rank(_ row: ExerciseRanks.Standing) -> some View {
        Text(language.text(row.title)).font(APEXFont.body(17, weight: .bold, cap: 48))
            .foregroundStyle(row.tier == 0 ? .white.opacity(0.72) : RankBadge.tint(row.tier))
    }

    private func progress(_ row: ExerciseRanks.Standing) -> some View {
        Text(row.progress(language)).font(APEXFont.body(15, weight: .semibold, cap: 41)).monospacedDigit()
    }
}

@MainActor func rankMovementName(_ id: String, _ language: LanguageState) -> String {
    language.text(ExerciseCatalog.all.first { $0.movementID == id }?.name ?? id)
}

private struct RankSheet<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content
    @Environment(\.dismiss) private var dismiss
    @State private var language = LanguageState.shared

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 15, content: content).padding(20)
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(language.text("Close")).accessibilityIdentifier("ranks.close")
                }
            }
            .foregroundStyle(.white)
            .background(rankBase.ignoresSafeArea())
        }
        .preferredColorScheme(.dark)
    }
}

private struct RankDetail: View {
    let row: ExerciseRanks.Standing
    @State private var language = LanguageState.shared
    @State private var variant = "push_up"
    @Environment(AppSession.self) private var session
    @State private var test: ChallengeAttempt?
    @State private var score: RankTestView.Score?
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let id = row.id == "push_up" ? variant : row.id
        StackingRow(spacing: 16) {
            RankBadge(tier: row.tier, size: 70)
            VStack(alignment: .leading, spacing: 4) {
                Text(language.text(row.title)).font(APEXFont.display(28))
                Text(row.progress(language)).font(APEXFont.body(17, weight: .bold, cap: 46))
                if row.tier < ExerciseRanks.rankNames.count {
                    Text(language.text("Next rank") + " · " + language.text(ExerciseRanks.rankNames[row.tier]))
                        .font(APEXFont.body(15, weight: .bold)).foregroundStyle(rankMint)
                }
            }
            if !textSize.isAccessibilitySize { Spacer(minLength: 0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if row.id == "push_up" {
            TileRow(spacing: 4) {
                variantButton("push_up", "Standard")
                variantButton("feet_elevated_push_up", "Feet elevated")
                variantButton("diamond_push_up", "Diamond")
            }
            .background(.white.opacity(0.1), in: .rect(cornerRadius: 15))
        }
        ChallengeDemo(id: id, name: rankMovementName(id, language)).id(id)
        if session.coachClientPolicy.canCreateCustomWorkouts {
            Button {
                if let operation = session.accountOperationLease() {
                    score = nil
                    test = ChallengeAttempt(movementID: id, operation: operation)
                }
            } label: {
                Label(language.text("Start Challenge Test"), systemImage: "play.fill")
                    .font(.headline).padding(.vertical, 6).frame(maxWidth: .infinity, minHeight: 54)
                    .foregroundStyle(rankBase).background(rankMint, in: .capsule)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("ranks.start")
            .fullScreenCover(item: $test) { attempt in
                RankTestView(attempt: attempt, row: row, result: $score)
            }
        }
        Text(language.text(row.track.days ? "Each practice day counts once, even with several sets."
                          : "Your best unassisted set counts. Added weight is optional."))
            .font(APEXFont.body(16, weight: .medium)).multilineTextAlignment(.center)
        // A rank name no longer fits beside the amount at the largest ordinary size.
        let stacked = textSize >= .xxxLarge
        ForEach(ExerciseRanks.rankNames.indices, id: \.self) { i in
            StackingRow(spacing: 12, from: .xxxLarge) {
                HStack {
                    RankBadge(tier: i + 1, size: 38).opacity(i <= row.tier ? 1 : 0.55)
                    if stacked { Spacer(); if i < row.tier { check } }
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(language.text(ExerciseRanks.rankNames[i])).font(APEXFont.display(18))
                    if i < row.tier {
                        Text(language.dateKey(row.earnedOn[i])).font(APEXFont.body(14)).foregroundStyle(.white.opacity(0.78))
                    } else if i == row.tier {
                        Text(language.text("Next rank")).font(APEXFont.body(14, weight: .bold)).foregroundStyle(rankMint)
                    }
                }
                if !stacked { Spacer(minLength: 2) }
                Text(row.amount(row.track.goals[i], language)).font(APEXFont.body(16, weight: .bold))
                if !stacked && i < row.tier { check }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(i == row.tier ? rankMint.opacity(0.13) : .white.opacity(0.06), in: .rect(cornerRadius: 18))
            .accessibilityElement(children: .combine)
        }
    }

    private var check: some View {
        Image(systemName: "checkmark.circle.fill").foregroundStyle(rankMint)
    }

    private func variantButton(_ id: String, _ label: String) -> some View {
        Button { variant = id } label: {
            WholeWordText(text: language.text(label)).font(APEXFont.body(14, weight: .bold))
                .multilineTextAlignment(.center).padding(.vertical, 6).frame(maxWidth: .infinity, minHeight: 46).padding(.horizontal, 2)
                .foregroundStyle(variant == id ? rankBase : .white)
                .background(variant == id ? rankMint : .clear, in: .rect(cornerRadius: 15))
        }
        .buttonStyle(.plain).accessibilityIdentifier("ranks." + id)
        .accessibilityAddTraits(variant == id ? .isSelected : [])
    }
}

private struct MixDetail: View {
    let mix: [ExerciseRanks.Practice]
    @State private var language = LanguageState.shared
    @State private var selected: String?
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        ScrollViewReader { reader in
            VStack(spacing: 12) {
                if let focus = mix.first(where: { $0.id == selected }) ?? mix.first {
                    Text(rankMovementName(focus.id, language)).font(APEXFont.display(25)).multilineTextAlignment(.center).id("demo")
                    ChallengeDemo(id: focus.id, name: rankMovementName(focus.id, language)).id(focus.id)
                }
                Text(language.text("Practice days · Last 28 days")).font(APEXFont.display(19))
                Text(language.text(mix.last?.days == 0 ? "Log a workout to personalize your suggestions."
                                   : "Your least practiced areas come first. Tap one to try a movement."))
                    .font(APEXFont.body(15)).multilineTextAlignment(.center).foregroundStyle(.white.opacity(0.82))
                ForEach(mix) { row in
                    let active = row.id == (selected ?? mix.first?.id)
                    Button {
                        selected = row.id
                        reader.scrollTo("demo", anchor: .top)
                    } label: {
                        // "Schulterkontrolle" no longer fits beside the days at the largest ordinary size.
                        StackingRow(spacing: 12, from: .xxxLarge) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(language.text(row.area.name)).font(APEXFont.display(17, cap: 38))
                                Text(rankMovementName(row.id, language)).font(APEXFont.body(14)).foregroundStyle(.white.opacity(0.8))
                            }
                            if textSize < .xxxLarge { Spacer(minLength: 4) }
                            HStack(spacing: 12) {
                                Text(row.days == 1 ? language.text("1 day") : language.format("%d days", row.days))
                                    .font(APEXFont.body(16, weight: .bold)).foregroundStyle(rankMint)
                                Image(systemName: active ? "play.circle.fill" : "play.circle")
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(13)
                        .background(active ? rankMint.opacity(0.16) : .white.opacity(0.065), in: .rect(cornerRadius: 16))
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("mix." + row.id)
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
        }
    }
}

struct RankPromotion: View {
    let row: ExerciseRanks.Standing
    var showTrack = true
    @State private var language = LanguageState.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(language.text("Rank up"), systemImage: "sparkles")
                .font(.headline).foregroundStyle(rankMint)
            if showTrack {
                Text(language.text(row.track.name) + " · " + row.amount(row.value, language))
                    .font(.body.weight(.semibold))
            }
            ForEach(row.promotions, id: \.self) { tier in
                RankReveal(tier: tier, index: tier - row.previousTier - 1, highest: tier == row.tier)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20).foregroundStyle(.white)
        .background(MedalGlass(glow: RankBadge.tint(row.tier), cornerRadius: 28))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workout-rank." + row.id)
    }
}

private struct RankReveal: View {
    let tier: Int
    let index: Int
    let highest: Bool
    @State private var language = LanguageState.shared
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var shown = false

    var body: some View {
        let tint = RankBadge.tint(tier)
        StackingRow(spacing: 16, from: .xxxLarge) {
            ZStack {
                if !reduced {
                    ForEach(0..<10, id: \.self) { ray in
                        Capsule().fill(ray.isMultiple(of: 2) ? tint : .white)
                            .frame(width: 2.5, height: highest ? 10 : 6)
                            .offset(y: shown ? (highest ? -46 : -30) : -13)
                            .rotationEffect(.degrees(Double(ray) * 36))
                            .opacity(shown ? 0 : 1)
                            .animation(.easeOut(duration: 0.64), value: shown)
                    }
                    Circle().stroke(tint, lineWidth: 2)
                        .scaleEffect(shown ? 1.48 : 0.38)
                        .opacity(shown ? 0 : 1)
                        .animation(.easeOut(duration: 0.65), value: shown)
                }
                RankBadge(tier: tier, size: highest ? 64 : 39)
                    .scaleEffect(reduced || shown ? 1 : 0.35)
                    .rotationEffect(.degrees(reduced || shown ? 0 : -15))
                    .animation(reduced ? nil : .spring(duration: 0.55, bounce: 0.38), value: shown)
            }
            .frame(width: 64, height: highest ? 70 : 44)
            Text(language.text(ExerciseRanks.rankNames[tier - 1]))
                .font(highest ? .title.bold() : .headline)
                .foregroundStyle(tint)
                .accessibilityIdentifier("ranks.promoted.\(tier)")
            if textSize < .xxxLarge { Spacer(minLength: 0) }
            Image(systemName: "checkmark").foregroundStyle(tint)
        }
        .opacity(shown ? 1 : 0)
        .animation(.easeOut(duration: 0.22), value: shown)
        .sensoryFeedback(.success, trigger: shown) { _, value in value && highest }
        .task {
            if !reduced { try? await Task.sleep(for: .milliseconds(270 * index)) }
            guard !Task.isCancelled else { return }
            shown = true
        }
    }
}

import SwiftUI

extension SkillMedals.Standing {
    var next: SkillMedals.Next? { SkillMedals.next(in: [self]) }

    @MainActor func amount(_ value: Int, _ language: LanguageState) -> String {
        switch drill.measure {
        case .holdSeconds: value == 1 ? language.text("1 second") : language.format("%d seconds", value)
        case .practiceDays: value == 1 ? language.text("1 day") : language.format("%d days", value)
        }
    }

    @MainActor func requirement(_ level: SkillMedals.Level, _ language: LanguageState) -> String {
        switch level {
        case .bronze: drill.bronze.map { amount($0, language) } ?? language.text("First practice")
        case .silver: amount(drill.silver, language)
        case .gold: amount(drill.gold, language)
        }
    }

    @MainActor func progressLabel(_ next: SkillMedals.Next, _ language: LanguageState) -> String {
        let required = drill.goal(next.level)
        let progress = next.missing.map { "\(required - $0) / " } ?? ""
        return language.text(next.level.name) + " · " + progress + requirement(next.level, language)
    }

    @MainActor func current(_ language: LanguageState) -> String {
        if drill.measure == .practiceDays { return amount(practiceDays, language) }
        guard let bestHoldSeconds else { return language.text("First practice") }
        return language.text("Best hold") + " · " + amount(bestHoldSeconds, language)
    }
}

struct SkillMedalsCard: View {
    let standings: [SkillMedals.Standing]
    @State private var language = LanguageState.shared
    @State private var selectedChapter = 2
    @State private var presented = false
    @State private var path: [String] = []
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let unlocked = standings.count > SkillMedals.drills.count
        let chapter = unlocked ? selectedChapter : 1
        let rows = chapter == 1 ? Array(standings.prefix(SkillMedals.drills.count)) : Array(standings.dropFirst(SkillMedals.drills.count))
        let count = SkillMedals.earned(rows)
        let lifetime = SkillMedals.earned(standings)
        let next = SkillMedals.next(in: rows)
        let untried = rows.filter { $0.practiceDays == 0 }
        let featured = next?.drill ?? untried.first(where: { $0.drill.movementID == (chapter == 2 ? "plank" : "single_leg_stand") })?.drill ?? untried.first?.drill
        let metal = next?.level ?? (featured == nil ? .gold : .bronze)
        VStack(alignment: .leading, spacing: 20) {
            ViewThatFits(in: .horizontal) {
                HStack { title; Spacer(minLength: 8); total(lifetime) }
                VStack(alignment: .leading) { title; total(lifetime) }
            }
            .accessibilityElement(children: .combine)
            if unlocked {
                HStack(spacing: 4) {
                    chapterButton(1)
                    chapterButton(2)
                }
                .padding(4).background(.white.opacity(0.09), in: .rect(cornerRadius: 18))
            }
            Button {
                path = featured.map { [$0.movementID] } ?? []
                presented = true
            } label: {
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 14)) : AnyLayout(HStackLayout(spacing: 16))
                layout {
                    MedalDisc(level: metal, size: 96, movementID: featured?.movementID)
                    VStack(alignment: .leading, spacing: 9) {
                        if featured != nil {
                            Text(language.text(chapter == 2 && count == 0 ? "Chapter 2 unlocked" : "Next medal"))
                                .font(APEXFont.body(14, weight: .bold))
                                .foregroundStyle(metal.metal.light)
                        }
                        if let next {
                            Text(SkillMedals.nextStep(next, language: language))
                                .font(APEXFont.display(19))
                            MedalMeter(next: next)
                        } else {
                            if let featured { Text(language.text(featured.name)).font(APEXFont.display(19)) }
                            if let first = untried.first(where: { $0.drill == featured }), chapter == 2 {
                                Text(language.text("Bronze") + " · " + first.requirement(.bronze, language))
                                    .font(APEXFont.body(17, weight: .semibold))
                            } else {
                                Text(language.text(count == 0 ? "Your first skill or balance drill earns a Bronze medal."
                                    : count == SkillMedals.total ? "Every medal earned." : "Any new skill or balance drill earns Bronze."))
                                    .font(featured == nil ? APEXFont.display(21) : APEXFont.body(15, weight: .semibold))
                            }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .multilineTextAlignment(.leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("medals.featured")
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 6))
            layout {
                ForEach(SkillMedals.Level.allCases, id: \.self) { tier in
                    let number = rows.filter { $0.earned(tier) != nil }.count
                    VStack(spacing: 5) {
                        HStack(spacing: 6) {
                            MedalDisc(level: tier, size: 22)
                            Text("\(number)").font(APEXFont.display(21))
                        }
                        Text(language.text(tier.name)).font(APEXFont.body(14, weight: .bold)).foregroundStyle(tier.metal.light)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(tier.metal.mid.opacity(0.115), in: .rect(cornerRadius: 17))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(language.text(tier.name)), \(number)")
                }
            }
            Button {
                path = []
                presented = true
            } label: {
                HStack {
                    Text(language.text("View all medals")).font(APEXFont.body(16, weight: .bold))
                    Image(systemName: "arrow.up.right").font(.body.bold())
                }
                .frame(maxWidth: .infinity)
                .foregroundStyle(Color(red: 0.10, green: 0.06, blue: 0.18))
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .background(LinearGradient(colors: [.white, Color(red: 0.86, green: 0.81, blue: 1)], startPoint: .leading, endPoint: .trailing), in: .capsule)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("medals.collection")
            if !unlocked {
                Label(language.text("Earn all 87 medals to unlock Chapter 2."), systemImage: "lock.fill")
                    .font(APEXFont.body(14, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.82))
                    .frame(maxWidth: .infinity)
            }
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MedalGlass(glow: metal.metal.mid, cornerRadius: 34))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("avatar.medals")
        .sheet(isPresented: $presented) {
            NavigationStack(path: $path) {
                MedalCollection(standings: rows)
                    .navigationTitle(language.text(chapter == 1 ? "Chapter 1" : "Chapter 2"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(language.text("Close"), systemImage: "xmark") { presented = false }
                        }
                    }
                    .navigationDestination(for: String.self) { id in
                        if let item = rows.first(where: { $0.drill.movementID == id }) {
                            MedalDetail(item: item)
                        }
                    }
            }
            .preferredColorScheme(.dark)
            .tint(.white)
            .presentationDragIndicator(.visible)
        }
    }

    private func chapterButton(_ number: Int) -> some View {
        let active = number == selectedChapter
        return Button {
            selectedChapter = number
        } label: {
            HStack(spacing: 6) {
                if number == 1 { Image(systemName: "checkmark.seal.fill") }
                VStack(spacing: 2) {
                    Text(language.text(number == 1 ? "Chapter 1" : "Chapter 2"))
                    let slice = number == 1 ? standings.prefix(SkillMedals.drills.count) : standings.dropFirst(SkillMedals.drills.count)
                    Text("\(SkillMedals.earned(Array(slice))) / \(SkillMedals.total)").font(APEXFont.mono(13, weight: .semibold))
                }
                .padding(.vertical, 6)
            }
            .font(APEXFont.body(15, weight: .bold))
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(active ? galleryBase : .white)
            .background(active ? Color(red: 0.84, green: 0.79, blue: 1) : .clear, in: .rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("medals.chapter.\(number)")
    }

    private var title: some View { Text(language.text("Medals")).font(APEXFont.display(27)) }

    private func total(_ count: Int) -> some View {
        Text(language.format("%d of %d", count, standings.count * SkillMedals.Level.allCases.count).replacingOccurrences(of: " ", with: "\u{00A0}"))
            .font(APEXFont.mono(14, weight: .bold)).padding(.horizontal, 12).padding(.vertical, 7)
            .background(.white.opacity(0.11), in: .capsule)
    }
}

private let galleryBase = Color(red: 0.055, green: 0.047, blue: 0.11)

private struct MedalCollection: View {
    let standings: [SkillMedals.Standing]
    @State private var language = LanguageState.shared

    var body: some View {
        let first = SkillMedals.next(in: standings)?.drill.movementID
        let started = standings.filter { $0.practiceDays > 0 && $0.level != .gold }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                group("In progress", started.filter { $0.drill.movementID == first } + started.filter { $0.drill.movementID != first })
                group("Gold", standings.filter { $0.level == .gold })
                group("To try", standings.filter { $0.practiceDays == 0 })
            }
            .padding(.horizontal, 18).padding(.bottom, 30)
        }
        .background(galleryBase.ignoresSafeArea())
    }

    @ViewBuilder private func group(_ title: String, _ items: [SkillMedals.Standing]) -> some View {
        if !items.isEmpty {
            HStack(alignment: .firstTextBaseline) {
                Text(language.text(title)).font(APEXFont.display(24))
                Text("\(items.count)").font(APEXFont.mono(15)).foregroundStyle(.secondary)
            }
            .accessibilityAddTraits(.isHeader)
            .padding(.top, 16).padding(.bottom, 4)
            ForEach(items, id: \.drill.movementID) { item in
                NavigationLink(value: item.drill.movementID) {
                    HStack(spacing: 14) {
                        MedalDisc(level: item.level ?? .bronze, size: 56, movementID: item.drill.movementID)
                            .saturation(item.level == nil ? 0 : 1).opacity(item.level == nil ? 0.55 : 1)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(language.text(item.drill.name)).font(APEXFont.display(18))
                            if let next = item.next {
                                MedalMeter(next: next)
                                Text(item.progressLabel(next, language))
                                    .foregroundStyle(next.level.metal.light)
                            } else {
                                Text(item.level == nil ? language.text("Bronze") + " · " + item.requirement(.bronze, language) : item.current(language))
                                    .foregroundStyle(.white.opacity(0.75))
                            }
                        }
                        .font(APEXFont.body(14, weight: .semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.secondary)
                    }
                    .padding(14)
                    .background(.white.opacity(0.065), in: .rect(cornerRadius: 23))
                    .multilineTextAlignment(.leading)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("medals.drill.\(item.drill.movementID)")
            }
        }
    }
}

private struct MedalDetail: View {
    let item: SkillMedals.Standing
    @State private var language = LanguageState.shared
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let level = item.level ?? .bronze
        ScrollView {
            VStack(spacing: 16) {
                ChallengeDemo(id: item.drill.movementID, name: item.drill.name, level: item.level)
                    .padding(.top, 8)
                VStack(spacing: 7) {
                    Text(language.text(item.drill.name)).font(APEXFont.display(29))
                    if item.level != nil || item.bestHoldSeconds != nil || (item.drill.measure == .practiceDays && item.practiceDays > 0) {
                        Text(item.current(language)).font(APEXFont.body(17, weight: .bold)).foregroundStyle(level.metal.light)
                    }
                    if item.drill.movementID == "rkc_plank" {
                        Text(language.text("Keep your fists closed and your whole body tense."))
                            .font(APEXFont.body(16, weight: .semibold))
                    }
                    Text(language.text(item.drill.measure == .holdSeconds
                        ? "Use one continuous hold. Separate holds don’t add up."
                        : "Each practice day counts once, even with several sets."))
                        .font(APEXFont.body(15, weight: .medium))
                        .foregroundStyle(.white.opacity(0.8)).padding(.top, 4)
                }
                .multilineTextAlignment(.center)
                ForEach(SkillMedals.Level.allCases, id: \.self) { tier in
                    milestone(tier)
                }
                if let next = item.next {
                    Text(SkillMedals.nextStep(next, language: language))
                        .font(APEXFont.body(16, weight: .bold)).foregroundStyle(next.level.metal.light)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 32)
        }
        .navigationTitle(language.text(item.drill.bronze == nil ? "Chapter 1" : "Chapter 2"))
        .background(RadialGradient(colors: [level.metal.mid.opacity(0.24), .clear], center: .init(x: 0.5, y: 0.15), startRadius: 0, endRadius: 255)
            .background(galleryBase).ignoresSafeArea())
    }

    private func milestone(_ tier: SkillMedals.Level) -> some View {
        let date = item.earned(tier)
        let next = item.next?.level == tier || (tier == .bronze && item.level == nil)
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 12))
        return VStack(spacing: 12) {
            layout {
                MedalDisc(level: tier, size: 42)
                VStack(alignment: .leading, spacing: 3) {
                    Text(language.text(tier.name)).font(APEXFont.display(19)).foregroundStyle(tier.metal.light)
                    Text(item.requirement(tier, language)).font(APEXFont.body(15, weight: .semibold))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let date {
                    Label(language.dateKey(date), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Color(red: 0.49, green: 0.96, blue: 0.8))
                } else if next {
                    Text(language.text("Next medal")).foregroundStyle(tier.metal.light)
                } else {
                    Image(systemName: "lock.fill").foregroundStyle(.secondary)
                }
            }
            .font(APEXFont.body(14, weight: .bold))
            if next, let target = item.next { MedalMeter(next: target) }
        }
        .padding(15)
        .background(tier.metal.mid.opacity(next ? 0.15 : 0.08), in: .rect(cornerRadius: 22))
        .overlay { if next { RoundedRectangle(cornerRadius: 22).strokeBorder(tier.metal.light.opacity(0.45)) } }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("medals.tier.\(tier.rawValue)")
    }
}

import SwiftUI

struct QuestTrail: View {
    let count: Int
    var names: [String] = []
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var type
    @State private var language = LanguageState.shared

    var body: some View {
        let completed = min(count, 3)
        let done = completed == 3
        let accent = done ? SkillMedals.Level.gold.metal.light : rankMint
        let prompt = switch completed {
        case 0: "Try 3 different medal or rank exercises this week."
        case 1: "Try 2 other medal or rank exercises."
        case 2: "Try 1 more medal or rank exercise to win."
        default: "Three different exercises this week."
        }
        VStack(alignment: .leading, spacing: 10) {
            StackingRow {
                Label(language.text(done ? "Weekly trophy earned" : "Weekly trophy"), systemImage: "trophy.fill")
                    .font(APEXFont.display(18, cap: 37))
                    .fixedSize(horizontal: false, vertical: true)
                if !type.isAccessibilitySize { Spacer(minLength: 6) }
                Text("\(completed) / 3").font(APEXFont.mono(15, weight: .bold)).fixedSize()
            }
            .foregroundStyle(accent)
            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { index in
                    Capsule().fill(index < completed ? accent : .white.opacity(0.17))
                        .frame(height: 7)
                }
            }
            .animation(reduced ? nil : .easeOut(duration: 0.3), value: completed)
            .accessibilityHidden(true)
            if !names.isEmpty {
                Text(language.text("Counted this week") + " · " + names.map { language.text($0) }.joined(separator: " · "))
                    .font(APEXFont.body(14, weight: .semibold)).foregroundStyle(.white.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !done || names.isEmpty {
                Text(language.text(prompt))
                    .font(APEXFont.body(15, weight: .bold, cap: 45))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("quest.week")
    }
}

struct QuestSpotlight: View {
    let item: SkillMedals.Standing?
    let canSwap: Bool
    let swap: () -> Void
    let open: () -> Void
    @State private var language = LanguageState.shared
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        VStack(spacing: 8) {
            StackingRow {
                Text(language.text(item == nil ? "Every medal earned." : "Next medal"))
                    .font(APEXFont.body(16, weight: .bold, cap: 41))
                if !type.isAccessibilitySize { Spacer() }
                if canSwap {
                    Button(action: swap) {
                        Label(language.text("Swap"), systemImage: "shuffle")
                            .font(APEXFont.body(15, weight: .bold)).foregroundStyle(rankMint)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("quest.swap")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: open) {
                // A long exercise name no longer fits beside the picture at the largest ordinary size.
                let layout = type >= .xxxLarge ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    if let item {
                        let target = item.next?.level ?? .bronze
                        ZStack {
                            Circle().fill(RadialGradient(colors: [.white, rankMint, Color.indigo], center: .center, startRadius: 6, endRadius: 65))
                            Circle().stroke(.white.opacity(0.45), lineWidth: 1).padding(6)
                            if let image = GuidedArtwork.challengePose(item.drill.movementID) {
                                Image(uiImage: image).resizable().scaledToFit().frame(height: 120)
                                    .overlay(alignment: .bottomTrailing) { MedalDisc(level: target, size: 37).offset(x: 10) }
                            } else {
                                MedalDisc(level: target, size: 86, movementID: item.drill.movementID)
                            }
                        }
                        .frame(width: 100, height: 120).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 8) {
                            Text(language.text(item.drill.name)).font(APEXFont.display(21, cap: 39))
                                .accessibilityLabel(item.next.map { SkillMedals.nextStep($0, language: language) } ?? language.text(item.drill.name))
                            Text(item.next.map { item.progressLabel($0, language) }
                                 ?? (language.text("Bronze") + " · " + item.requirement(.bronze, language)))
                                .font(APEXFont.body(15, weight: .bold, cap: 38)).foregroundStyle(target.metal.light)
                            if let next = item.next { MedalMeter(next: next) }
                            // Beside the picture the words matter more than the symbol.
                            ViewThatFits(in: .horizontal) {
                                Label(language.text("View quest"), systemImage: "play.fill")
                                Text(language.text("View quest")).fixedSize(horizontal: false, vertical: true)
                            }
                            .font(APEXFont.body(15, weight: .bold, cap: 40)).foregroundStyle(rankBase)
                            .padding(.horizontal, 12).padding(.vertical, 10).background(rankMint, in: .rect(cornerRadius: 20))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        MedalDisc(level: .gold, size: 76)
                        Text(language.text("View all medals")).font(.headline)
                    }
                }
                .id(item?.drill.movementID)
                .transition(.opacity.combined(with: .scale(scale: 0.95)))
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityIdentifier("medals.featured")
            .animation(reduced ? nil : .easeInOut(duration: 0.25), value: item?.drill.movementID)
        }
        .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 18)
        .background(LinearGradient(colors: [.indigo.opacity(0.46), .white.opacity(0.05)], startPoint: .bottomLeading, endPoint: .topTrailing),
                    in: .rect(cornerRadius: 25))
    }
}

struct TrophyShelf: View {
    let trophies: [MedalQuest.Trophy]
    @State private var language = LanguageState.shared
    @State private var show = false
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let stacked = type.isAccessibilitySize
        let total = Group {
            Spacer()
            Text("\(trophies.count)").font(.headline.monospacedDigit())
            Image(systemName: "chevron.right").font(.footnote.bold())
        }
        Button { show = true } label: {
            StackingRow(spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "trophy.fill").foregroundStyle(.yellow)
                    if stacked { total }
                }
                Text(language.text("Weekly trophies")).font(.headline)
                if !stacked { total }
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .padding(.vertical, stacked ? 10 : 0)
            .padding(.horizontal, 16).frame(minHeight: 46)
            .background(.yellow.opacity(0.11), in: .rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("quest.trophies")
        .sheet(isPresented: $show) {
            NavigationStack {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(trophies) { trophy in
                            StackingRow(spacing: 16) {
                                Image(systemName: "trophy.fill").font(.largeTitle)
                                    .foregroundStyle(.yellow.gradient)
                                    .shadow(color: .yellow.opacity(0.3), radius: 14)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(language.dateKey(trophy.id)).font(.headline).foregroundStyle(.yellow)
                                    Text(trophy.names.map { language.text($0) }.joined(separator: " · "))
                                        .font(.body.weight(.medium))
                                }
                                .dynamicTypeSize(...DynamicTypeSize.accessibility4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(18).background(MedalGlass(glow: .orange, cornerRadius: 22))
                            .accessibilityElement(children: .combine)
                        }
                    }.padding()
                }
                .background(rankBase.ignoresSafeArea())
                .navigationTitle(language.text("Weekly trophies"))
                .toolbar { Button(language.text("Done")) { show = false } }
            }
            .preferredColorScheme(.dark)
        }
    }
}

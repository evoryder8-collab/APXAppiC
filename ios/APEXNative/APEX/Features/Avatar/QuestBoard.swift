import SwiftUI

struct QuestTrail: View {
    let count: Int
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var language = LanguageState.shared
    @State private var appeared = false

    var body: some View {
        let done = count >= 3
        let accent = done ? SkillMedals.Level.gold.metal.light : rankMint
        let title = language.text(done ? "Weekly quest complete" : "Weekly quest")
        let score = "\(min(count, 3)) / 3"
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(title).font(APEXFont.display(18))
                Spacer()
                Text(score).font(APEXFont.mono(16, weight: .bold))
            }
            .foregroundStyle(accent)
            HStack(spacing: 0) {
                ForEach(1...3, id: \.self) { index in
                    let lit = index <= count && (appeared || reduced)
                    ZStack {
                        RoundedRectangle(cornerRadius: 7).fill(lit ? rankMint.gradient : Color.white.opacity(0.14).gradient)
                            .frame(width: 24, height: 24).rotationEffect(.degrees(45))
                            .shadow(color: rankMint.opacity(lit ? 0.42 : 0), radius: 7)
                        Image(systemName: lit ? "checkmark" : "sparkle")
                            .font(.caption.bold()).foregroundStyle(lit ? rankBase : .white.opacity(0.55))
                    }
                    .frame(width: 34, height: 34)
                    .scaleEffect(lit ? 1 : 0.88)
                    .animation(reduced ? nil : .spring(duration: 0.52, bounce: 0.42).delay(Double(index) * 0.11), value: lit)
                    Capsule().fill(.white.opacity(0.13)).frame(height: 4)
                        .overlay(alignment: .leading) {
                            Capsule().fill(rankMint).scaleEffect(x: lit ? 1 : 0, anchor: .leading)
                                .animation(reduced ? nil : .easeOut(duration: 0.23).delay(Double(index) * 0.11), value: lit)
                        }
                }
                Image(systemName: "trophy.fill").font(.title2.bold())
                    .foregroundStyle(done ? .yellow : .white.opacity(0.42))
                    .frame(width: 40).shadow(color: .yellow.opacity(done ? 0.52 : 0), radius: 9)
                    .scaleEffect(done && (appeared || reduced) ? 1.12 : 0.92)
                    .animation(reduced ? nil : .spring(duration: 0.6, bounce: 0.4).delay(0.6), value: appeared)
            }
            Text(language.text(done ? "Three different exercises this week." : "Try 3 different medal or rank exercises this week."))
                .font(APEXFont.body(15, weight: .medium)).foregroundStyle(.white.opacity(0.86))
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { appeared = true }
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
            HStack {
                Text(language.text(item == nil ? "Every medal earned." : "Next quest"))
                    .font(APEXFont.body(16, weight: .bold))
                Spacer()
                if canSwap {
                    Button(action: swap) {
                        Label(language.text("Swap"), systemImage: "shuffle")
                            .font(APEXFont.body(15, weight: .bold)).foregroundStyle(rankMint)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("quest.swap")
                }
            }
            Button(action: open) {
                let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing: 12))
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
                            Text(language.text(item.drill.name)).font(APEXFont.display(21))
                                .accessibilityLabel(item.next.map { SkillMedals.nextStep($0, language: language) } ?? language.text(item.drill.name))
                            Text(item.next.map { item.progressLabel($0, language) }
                                 ?? (language.text("Bronze") + " · " + item.requirement(.bronze, language)))
                                .font(APEXFont.body(15, weight: .bold)).foregroundStyle(target.metal.light)
                            if let next = item.next { MedalMeter(next: next) }
                            Label(language.text("View quest"), systemImage: "play.fill")
                                .font(APEXFont.body(15, weight: .bold)).foregroundStyle(rankBase)
                                .padding(.horizontal, 12).padding(.vertical, 10).background(rankMint, in: .capsule)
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

    var body: some View {
        Button { show = true } label: {
            HStack(spacing: 10) {
                Image(systemName: "trophy.fill").foregroundStyle(.yellow)
                Text(language.text("Weekly trophies")).font(.headline)
                Spacer()
                Text("\(trophies.count)").font(.headline.monospacedDigit())
                Image(systemName: "chevron.right").font(.footnote.bold())
            }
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
                            HStack(spacing: 16) {
                                Image(systemName: "trophy.fill").font(.largeTitle)
                                    .foregroundStyle(.yellow.gradient)
                                    .shadow(color: .yellow.opacity(0.3), radius: 14)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(language.dateKey(trophy.id)).font(.headline).foregroundStyle(.yellow)
                                    Text(trophy.names.map { language.text($0) }.joined(separator: " · "))
                                        .font(.body.weight(.medium))
                                }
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

import SwiftUI

extension GuidedArtwork {
    @MainActor static func challengePose(_ id: String) -> UIImage? {
        image(id + "-challenge") ?? image(id) ?? image(id + "-1")
    }
}

extension SkillMedals.Level {
    /// Three metals that stay apart on the dark card: copper-red bronze, cool blue-white silver, yellow gold.
    var metal: (light: Color, mid: Color, deep: Color) {
        switch self {
        case .bronze: (Color(red: 1.0, green: 0.74, blue: 0.55), Color(red: 0.80, green: 0.42, blue: 0.20), Color(red: 0.42, green: 0.17, blue: 0.07))
        case .silver: (Color(red: 0.97, green: 0.99, blue: 1.0), Color(red: 0.70, green: 0.77, blue: 0.88), Color(red: 0.33, green: 0.39, blue: 0.50))
        case .gold: (Color(red: 1.0, green: 0.96, blue: 0.62), Color(red: 1.0, green: 0.77, blue: 0.12), Color(red: 0.66, green: 0.42, blue: 0.0))
        }
    }
}

/// Dark frosted glass lit from behind by the metal it holds. The glows sit in overlays so they never size the card.
struct MedalGlass: View {
    let glow: Color
    let cornerRadius: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Rectangle()
            .fill(.ultraThinMaterial)
            .environment(\.colorScheme, .dark)
            .overlay {
                LinearGradient(colors: [Color(red: 0.035, green: 0.03, blue: 0.085).opacity(0.9), Color(red: 0.085, green: 0.045, blue: 0.16).opacity(0.86)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            .overlay(alignment: .topTrailing) {
                Circle().fill(glow.opacity(0.34)).frame(width: 240, height: 240).blur(radius: 70).offset(x: 90, y: -120)
            }
            .overlay(alignment: .bottomLeading) {
                Circle().fill(APEXColor.violet.opacity(0.30)).frame(width: 220, height: 220).blur(radius: 80).offset(x: -100, y: 120)
            }
            .clipShape(shape)
            .shadow(color: glow.opacity(0.24), radius: 28, y: 14)
    }
}

/// A metal rim surrounds an enamel inset. Use the guided illustration as a die for this particular skill.
struct MedalDisc: View {
    let level: SkillMedals.Level
    var size: CGFloat = 28
    var movementID: String?

    var body: some View {
        let m = level.metal
        let rim = AngularGradient(colors: [m.mid, m.deep, m.light, .white, m.mid, m.deep, m.mid, .white, m.light, m.mid], center: .center)
        ZStack {
            Circle().fill(rim)
            Circle().fill(.black.opacity(0.66)).padding(size * 0.04)
            Circle().fill(rim).padding(size * 0.055)
            Circle().fill(Color(red: 0.06, green: 0.05, blue: 0.12))
                .overlay {
                    Circle().fill(LinearGradient(colors: [m.mid.opacity(0.46), .clear, m.mid.opacity(0.18)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                }
                .padding(size * 0.115)
            if size >= 60 {
                Circle()
                    .stroke(rim, style: StrokeStyle(lineWidth: size * 0.022, dash: [size * 0.009, size * 0.041]))
                    .padding(size * 0.15)
            }
            Group {
                if let movementID, let image = GuidedArtwork.challengePose(movementID) {
                    LinearGradient(colors: [.white, m.light, m.mid], startPoint: .top, endPoint: .bottom)
                        .mask { Image(uiImage: image).resizable().scaledToFit() }
                        .padding(size * 0.21)
                } else {
                    Image(systemName: "star.fill")
                        .font(.system(size: size * 0.4, weight: .bold))
                        .foregroundStyle(m.light)
                }
            }
            .shadow(color: .black.opacity(0.7), radius: size * 0.02, y: size * 0.025)
        }
        .frame(width: size, height: size)
        .shadow(color: m.mid.opacity(0.34), radius: size * 0.19, y: size * 0.03)
        .accessibilityHidden(true)
    }
}

extension MedalDisc {
    @MainActor func reportImage() -> UIImage? {
        let renderer = ImageRenderer(content: self.padding(size * 0.12).mask {
            RadialGradient(colors: [.white, .clear], center: .center, startRadius: size * 0.51, endRadius: size * 0.62)
        })
        renderer.scale = 3
        return renderer.uiImage
    }
}

struct MedalMeter: View {
    let next: SkillMedals.Next
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        if let missing = next.missing {
            let goal = next.drill.goal(next.level)
            let metal = next.level.metal
            GeometryReader { proxy in
                Capsule().fill(.white.opacity(0.14))
                    .overlay(alignment: .leading) {
                        Capsule().fill(LinearGradient(colors: [metal.mid, metal.light], startPoint: .leading, endPoint: .trailing))
                            .frame(width: proxy.size.width * (appeared || reduceMotion ? CGFloat(goal - missing) / CGFloat(goal) : 0))
                            .shadow(color: metal.mid.opacity(0.7), radius: 5)
                    }
            }
            .frame(height: 7)
            .onAppear { appeared = true }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.55), value: appeared)
            .accessibilityHidden(true)
        }
    }
}

/// The challenge uses the same model and cadence as the player. A hold stays still for inspection.
struct ChallengeDemo: View {
    let id, name: String
    var level: SkillMedals.Level? = nil
    var onSelect: (() -> Void)? = nil
    @State private var language = LanguageState.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var playing: Bool?
    @State private var slow = false
    @State private var start = Date.now
    @State private var offset: TimeInterval = 0
    private var running: Bool { playing ?? !reduceMotion }

    var body: some View {
        let artwork = GuidedArtwork.reference(id)
        VStack(spacing: 0) {
            if let seconds = artwork.previewSeconds, let frames = artwork.motionFrames() {
                TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !running)) { tick in
                    let elapsed = position(at: tick.date)
                    if id == "flying_lunge", let url = FlyingLungePlayback.url {
                        let playback = FlyingLungePlayback(elapsed: elapsed)
                        GuidedVideo(url: url, seconds: playback.seconds, speed: running ? playback.rate * (slow ? 0.5 : 1) : 0)
                            .aspectRatio(4.0 / 3.0, contentMode: .fit)
                            .clipShape(.rect(cornerRadius: 18))
                            .frame(maxWidth: .infinity).frame(height: 222)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(language.text(name))
                            .accessibilityIdentifier("flying-lunge-video")
                    } else {
                        let index = artwork.demonstrationFrame(seconds: seconds, elapsed: elapsed) ?? 0
                        model(frames[index])
                    }
                }
                .overlay { selectionSurface }
                HStack(spacing: 10) {
                    Button {
                        updateClock()
                        playing = !running
                    } label: {
                        Image(systemName: running ? "pause.fill" : "play.fill").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(language.text(running ? "Pause" : "Play demo"))
                    .accessibilityIdentifier("medals.demo.toggle")
                    Text(language.text("Example pace")).font(APEXFont.body(14, weight: .semibold))
                    Spacer()
                    Button {
                        updateClock()
                        slow.toggle()
                    } label: {
                        Text(slow ? "0.5×" : "1×").font(APEXFont.mono(15, weight: .bold))
                            .frame(minWidth: 60, minHeight: 44)
                            .background(.white.opacity(0.14), in: .capsule)
                    }
                    .accessibilityLabel(language.text("Playback speed"))
                    .accessibilityValue(slow ? "0.5×" : "1×")
                }
                .buttonStyle(.plain)
                .padding(6).padding(.horizontal, 5)
                .background(Color(red: 0.145, green: 0.115, blue: 0.24))
            } else if let pose = GuidedArtwork.challengePose(id) {
                model(pose)
                    .overlay { selectionSurface }
            }
        }
        .background(LinearGradient(colors: [Color(red: 0.96, green: 0.97, blue: 1), Color(red: 0.81, green: 0.79, blue: 0.95)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
        .clipShape(.rect(cornerRadius: 27))
        .onChange(of: reduceMotion) { _, reduced in
            if reduced { playing = false; offset = 0 }
        }
    }

    // Only the picker selects an exercise. Keep the playback controls outside this surface.
    @ViewBuilder private var selectionSurface: some View {
        if let onSelect {
            Button(action: onSelect) {
                Color.clear.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel([language.text("Add exercise"), language.text(name)].joined(separator: ", "))
            .accessibilityIdentifier("movement-picker-preview-\(id)")
        }
    }

    private func model(_ image: UIImage) -> some View {
        Image(uiImage: image).resizable().scaledToFit()
            .shadow(color: .black.opacity(0.16), radius: 7, y: 6)
            .padding(14)
            .frame(maxWidth: .infinity).frame(height: 222)
            .accessibilityLabel(language.text(name))
            .overlay(alignment: .topTrailing) {
                if let level {
                    MedalDisc(level: level, size: 46, movementID: id).padding(12)
                }
            }
    }

    private func position(at date: Date) -> TimeInterval {
        offset + (running ? max(0, date.timeIntervalSince(start)) * (slow ? 0.5 : 1) : 0)
    }

    private func updateClock() {
        let now = Date.now
        offset = position(at: now)
        start = now
    }
}

import SwiftUI

extension View {
    /// The big moment of a page that is already open. It lies over the whole page, which waits complete under it.
    /// `day` is the one the save belongs to.
    func bigMoment(_ moment: Celebration.Moment?, on day: String, close: @escaping () -> Void) -> some View {
        modifier(BigMomentPage(moment: moment, day: day, close: close))
    }
}

private struct BigMomentPage: ViewModifier {
    @Environment(AppSession.self) private var session
    let moment: Celebration.Moment?
    let day: String
    let close: () -> Void
    /// The second tap of a double tap on Continue is not meant for the page under it, where Done stands in the same place.
    @State private var isSettling = false

    func body(content: Content) -> some View {
        content
            .accessibilityHidden(moment != nil)
            .allowsHitTesting(moment == nil && !isSettling)
            .overlay {
                if let moment, let trophy = moment.trophy {
                    BigMoment(moment: moment, trophy: trophy, day: day, close: close)
                        .transition(.opacity)
                        .onAppear {
                            guard let ownerID = session.profile?.userID else { return }
                            Celebration.rememberBig(today: session.data.accountDay(), ownerID: ownerID, defaults: session.defaults)
                        }
                }
            }
            .animation(APEXMotion.calm, value: moment)
            // It belongs to the account that earned it.
            .onChange(of: session.profile?.userID) { earner, _ in if earner != nil { close() } }
            .onChange(of: moment == nil) { _, isOver in
                guard isOver else { return }
                AccessibilityNotification.ScreenChanged().post()
                isSettling = true
            }
            .task(id: isSettling) {
                guard isSettling else { return }
                try? await Task.sleep(for: .seconds(0.35))
                isSettling = false
            }
    }
}

extension Celebration.Moment {
    /// The object on the stage, or nil for everything that is only ever a card.
    var trophy: Trophy? {
        switch events.first {
        case .firstWorkout: .firstWorkout
        case .rank(let track, let tier): .rank(track: track, tier: tier)
        case .chapter(let number): .chapter(number)
        case .fullWeek(_, let trained): .week(trained)
        default: nil
        }
    }
}

extension Trophy {
    /// Real recordings. Where they come from stands in docs/moment-sounds.md.
    var chime: URL? {
        let name = switch self {
        case .firstWorkout: "first-workout"
        case .rank: "rank"
        case .chapter: "chapter"
        case .week: "week"
        }
        return Bundle.main.url(forResource: name, withExtension: "m4a", subdirectory: "MomentSounds")
    }
}

/// One rare achievement on a dark stage: its object, the person's own number and the words of the card.
/// It stands in nobody's way: a tap anywhere but on Share ends it, from the first frame.
struct BigMoment: View {
    @State private var language = LanguageState.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var isRead: Bool
    @State private var shown = false
    @State private var hasLanded = false
    /// Of the words. Where they need more than the page has, they scroll.
    @State private var height = CGFloat.infinity
    let moment: Celebration.Moment
    let trophy: Trophy
    let day: String
    let close: () -> Void

    private var words: CelebrationWords { CelebrationWords(moment: moment, language: language) }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            // The buttons and the words take the room they need first, so with large text the object gets smaller.
            TrophyView(trophy: trophy) {
                hasLanded = true
                WorkoutAudioCoach.shared.ringChime()
            }
            .frame(maxWidth: .infinity, minHeight: 120, maxHeight: 400)
            .background {
                MomentLamp(tint: trophy.tint)
                    .opacity(hasLanded || reduceMotion ? 1 : 0.6)
                    .animation(.easeOut(duration: 0.7), value: hasLanded)
            }
            .layoutPriority(1)
            .onAppear { WorkoutAudioCoach.shared.prepareChime(trophy.chime) }
            .onDisappear { WorkoutAudioCoach.shared.fadeChime() }
            ScrollView {
                said.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: height)
            .mask { softEdges }
            .layoutPriority(2)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(words.sentence)
            .accessibilityAction { close() }
            .accessibilityFocused($isRead)
            .accessibilityIdentifier("big-moment")
            Spacer(minLength: 0)
            buttons.layoutPriority(3)
        }
        .frame(maxWidth: .infinity)
        .foregroundStyle(.white)
        .background(MomentLamp.stage.ignoresSafeArea())
        // Up to the edges of the glass, beyond the safe area.
        .contentShape(Rectangle().inset(by: -100))
        .onTapGesture(perform: close)
        .statusBarHidden()
        .ignoresSafeArea(.keyboard)
        .sensoryFeedback(.impact(weight: .heavy), trigger: hasLanded)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, close)
        .task {
            shown = true
            // Once the page that opened with it has made its own announcement, which would take the focus back.
            do { try await Task.sleep(for: .seconds(0.7)) } catch { return }
            isRead = true
        }
    }

    /// The page that holds it needs a third of a second to come to rest.
    private func arrives(_ animation: Animation, at second: Double) -> Animation {
        reduceMotion ? APEXMotion.calm : animation.delay(0.35 + second)
    }

    private var said: some View {
        let words = words, main = words.main
        return VStack(spacing: 6) {
            if let figure = main.figure {
                CelebrationWords.number(figure, size: 76)
                    .scaleEffect(shown || reduceMotion ? 1 : 0.7)
                    .modifier(FadesIn(shown: shown, animation: arrives(APEXMotion.land, at: 0.6)))
            }
            VStack(spacing: 6) {
                Text(main.title).font(APEXFont.display(main.figure == nil ? 38 : 28))
                if let detail = main.detail {
                    Text(detail).font(APEXFont.body(17, weight: .medium, cap: 34)).foregroundStyle(quiet)
                }
            }
            .modifier(FadesIn(shown: shown, animation: arrives(APEXMotion.calm, at: 0.95)))
            if !words.others.isEmpty {
                CelebrationLines(words: words, quiet: quiet, shown: shown) { arrives(APEXMotion.calm, at: 1.1 + Double($0) * 0.08) }
                    .frame(maxWidth: 360)
                    .padding(.top, 26)
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.vertical, Self.edge)
    }

    private static let edge: CGFloat = 14

    /// Words that scroll under the edge thin out. At rest only the empty margin of the words lies there.
    private var softEdges: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: Self.edge)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: Self.edge)
        }
    }

    private var quiet: Color { .white.opacity(0.74) }

    private var buttons: some View {
        VStack(spacing: 2) {
            let poster = MomentPoster(moment: moment, trophy: trophy, day: day)
            ShareLink(item: poster, preview: SharePreview(words.main.title, image: poster)) {
                let shape = RoundedRectangle(cornerRadius: 19, style: .continuous)
                Label(language.text("Share"), systemImage: "square.and.arrow.up")
                    .font(APEXFont.body(17, weight: .bold, cap: 40))
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(.white.opacity(0.13), in: shape)
                    .overlay {
                        shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.06)], startPoint: .top, endPoint: .bottom),
                                           lineWidth: 1)
                    }
                    .contentShape(shape)
            }
            .accessibilityIdentifier("big-moment-share")
            Button(action: close) {
                Text(language.text("Continue"))
                    .font(APEXFont.body(17, weight: .semibold, cap: 40))
                    .foregroundStyle(quiet)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .contentShape(.rect)
            }
            .accessibilityIdentifier("big-moment-continue")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 24)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }
}

/// The one light of the stage. It stands behind the object and reaches past every edge of the screen,
/// so nowhere is there a border where it ends.
struct MomentLamp: View {
    static let stage = Color(red: 0.03, green: 0.03, blue: 0.055)
    let tint: Color

    var body: some View {
        RadialGradient(stops: [.init(color: tint.opacity(0.62), location: 0), .init(color: tint.opacity(0.36), location: 0.18),
                               .init(color: tint.opacity(0.17), location: 0.4), .init(color: tint.opacity(0.05), location: 0.7),
                               .init(color: .clear, location: 1)],
                       center: .center, startRadius: 0, endRadius: 460)
            .frame(width: 920, height: 920)
            .allowsHitTesting(false)
    }
}

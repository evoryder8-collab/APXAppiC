import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

/// Opens a room for the workout on screen: now or at a time, with friends or,
/// for a coach, as a class.
struct TrainTogetherHostSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var language = LanguageState.shared
    let title: String
    let plan: TrainTogether.Plan
    let accent: Color
    let onOpen: (TrainTogetherRoom) -> Void

    @State private var kind = TrainTogether.Kind.friends
    @State private var startNow = true
    @State private var startsAt = Date().addingTimeInterval(3_600)
    @State private var canHostClass = false
    @State private var allowed: Bool?
    @State private var working = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(language.text(title))
                        .font(APEXFont.display(22, cap: 37))
                    Text(plan.exercises.isEmpty
                         ? language.text("Everyone ticks the kit they have, then you spin the wheel for the workout.")
                         : plan.exercises.count == 1
                         ? language.text("1 exercise") : language.format("%d exercises", plan.exercises.count))
                        .font(plan.exercises.isEmpty ? APEXFont.body(13, weight: .medium, cap: 31) : APEXFont.mono(11))
                        .foregroundStyle(APEXColor.secondaryInk)
                }
                if canHostClass {
                    Section {
                        Picker(language.text("Who is coming"), selection: $kind) {
                            Text(language.text("With friends")).tag(TrainTogether.Kind.friends)
                            Text(language.text("Class")).tag(TrainTogether.Kind.class)
                        }
                        .pickerStyle(.segmented)
                    }
                }
                Section {
                    Toggle(language.text("Start now"), isOn: $startNow)
                    if !startNow {
                        DatePicker(language.text("Starts"), selection: $startsAt, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                    }
                } footer: {
                    Text(language.text(kind == .friends
                        ? "Up to 10 people. Everyone can pause, add time and start the next set."
                        : "Up to 50 people. Only you control the workout; everyone follows your screen."))
                }
                if let message {
                    Section { Text(language.text(message)).foregroundStyle(.orange) }
                }
            }
            // Past this size "entrenamientos" in a message is wider than a row.
            .dynamicTypeSize(...DynamicTypeSize.accessibility3)
            .navigationTitle(language.text(plan.exercises.isEmpty ? "Group workout" : "Train together"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // A room being opened must reach its screen, or it would stay open with nobody in it.
                    Button(language.text("Cancel")) { dismiss() }
                        .disabled(working)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(language.text("Open room")) { open() }
                        .disabled(working || allowed != true)
                        .accessibilityIdentifier("train-together-open-room")
                }
            }
            .interactiveDismissDisabled(working)
            .task {
                guard let client = session.trainTogetherClient else {
                    allowed = false
                    message = TrainTogetherError.unavailable.message
                    return
                }
                let access = await TrainTogetherRoom.access(client: client)
                allowed = access.allowed
                canHostClass = access.canHostClass
                if !access.allowed { message = TrainTogetherError.premiumRequired.message }
            }
        }
    }

    private func open() {
        guard let client = session.trainTogetherClient else { return }
        working = true
        message = nil
        Task {
            defer { working = false }
            do {
                let room = try await TrainTogetherRoom.create(
                    client: client, kind: kind, title: title,
                    startsAt: startNow ? Date() : startsAt, plan: plan
                )
                dismiss()
                onOpen(room)
            } catch let error as TrainTogetherError {
                message = error.message
            } catch {
                message = TrainTogetherError.unavailable.message
            }
        }
    }
}

/// The code a link, a message or the welcome screen brought, then the room.
private struct TrainTogetherJoinSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var language = LanguageState.shared
    @State var code: String
    let onJoined: (TrainTogetherRoom) -> Void
    @State private var working = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            // Large text is taller than half a screen, and "Join" is the last thing on it.
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(language.text("Enter the code from the person you're training with, or paste their link."))
                        .font(APEXFont.body(15, weight: .medium))
                        .foregroundStyle(APEXColor.secondaryInk)
                    HStack(spacing: 12) {
                        TextField(language.text("Code"), text: $code)
                            .font(APEXFont.mono(26, cap: 48))
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .padding(14)
                            .background(.white.opacity(0.7), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .tapFocusesField()
                            .accessibilityIdentifier("train-together-code")
                        PasteButton(payloadType: String.self) { strings in
                            if let found = strings.lazy.compactMap(TrainTogether.code(in:)).first {
                                code = found
                            }
                        }
                        .labelStyle(.iconOnly)
                    }
                    if let message {
                        Text(language.text(message))
                            .font(APEXFont.body(13, weight: .semibold))
                            .foregroundStyle(.orange)
                    }
                    Button {
                        join()
                    } label: {
                        if working { ProgressView().tint(.white) } else { Text(language.text("Join")) }
                    }
                    .buttonStyle(APEXPrimaryButtonStyle(color: APEXColor.violet))
                    .disabled(working || TrainTogether.code(in: code) == nil)
                    .accessibilityIdentifier("train-together-join-confirm")
                }
                .padding(20)
            }
            .scrollBounceBehavior(.basedOnSize)
            .navigationTitle(language.text("Join a workout"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.text("Cancel")) {
                        session.pendingTrainTogetherCode = nil
                        dismiss()
                    }
                    .disabled(working)
                }
            }
            .interactiveDismissDisabled(working)
            .task {
                if TrainTogether.code(in: code) != nil { join() }
            }
        }
    }

    private func join() {
        guard !working, let found = TrainTogether.code(in: code),
              let client = session.trainTogetherClient else { return }
        working = true
        message = nil
        // A saved code is tried once; it must never retry itself on every launch.
        session.pendingTrainTogetherCode = nil
        Task {
            defer { working = false }
            do {
                let room = try await TrainTogetherRoom.join(client: client, code: found)
                dismiss()
                onJoined(room)
            } catch {
                message = ((error as? TrainTogetherError) ?? .unavailable).message
            }
        }
    }
}

/// Presents the join sheet when "Join" asks for it or a waiting code has its
/// turn, or the host sheet when "Start" does, then the room full screen.
struct TrainTogetherFlow: ViewModifier {
    @Environment(AppSession.self) private var session
    @State private var opened: OpenedRoom?
    /// Held until the sheet has finished closing, so the room can open.
    @State private var arrived: OpenedRoom?

    private struct OpenedRoom: Identifiable {
        let id: UUID
        let room: TrainTogetherRoom
    }

    private enum Sheet: String, Identifiable {
        case start, join
        var id: String { rawValue }
    }

    private var request: Sheet? {
        guard opened == nil, arrived == nil else { return nil }
        if session.trainTogetherJoinRequested { return .join }
        return session.trainTogetherStartRequested ? .start : nil
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: session.popUp) { _, popUp in if popUp == .joinWorkout { session.trainTogetherJoinRequested = true } }
            // Presented by item, so a closing sheet keeps showing what it was opened for.
            .sheet(item: Binding(
                get: { request },
                set: { sheet in
                    if sheet == nil {
                        // A code that arrived behind the "Start" sheet still waits for its turn.
                        if session.trainTogetherJoinRequested { session.pendingTrainTogetherCode = nil }
                        session.trainTogetherJoinRequested = false
                        session.trainTogetherStartRequested = false
                    }
                }
            ), onDismiss: {
                opened = arrived
                arrived = nil
            }) { sheet in
                Group {
                    if sheet == .start {
                        TrainTogetherHostSheet(
                            title: "Group workout",
                            plan: TrainTogether.Plan(name: "Group workout", warmupText: "", warmupDuration: 0, exercises: []),
                            accent: APEXColor.violet
                        ) { room in
                            session.trainTogetherStartRequested = false
                            arrived = OpenedRoom(id: room.info.id, room: room)
                        }
                    } else {
                        TrainTogetherJoinSheet(code: session.pendingTrainTogetherCode ?? "") { room in
                            session.trainTogetherJoinRequested = false
                            arrived = OpenedRoom(id: room.info.id, room: room)
                        }
                        .presentationDetents([.medium])
                    }
                }
                .environment(session)
            }
            .fullScreenCover(item: $opened) { opened in
                TrainTogetherRoomScreen(room: opened.room)
                    .environment(session)
            }
    }
}

extension View {
    func trainTogetherFlow() -> some View { modifier(TrainTogetherFlow()) }

    func trainTogetherHostFlow(
        isPresented: Binding<Bool>, day: ProgramDay?, exercises: [Exercise], warmupText: String,
        warmupDuration: Int, accent: Color, lite: Bool, date: String
    ) -> some View {
        modifier(TrainTogetherHostFlow(
            isPresented: isPresented, day: day, exercises: exercises, warmupText: warmupText,
            warmupDuration: warmupDuration, accent: accent, lite: lite, date: date
        ))
    }
}

/// "Train together" beside a day's start buttons.
struct TrainTogetherHostButton: View {
    @State private var language = LanguageState.shared
    let accent: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(language.text("Train together"), systemImage: "person.2.fill")
                .frame(maxWidth: .infinity)
                // Past this size "Antrenament" is wider than the button.
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
        .buttonStyle(.bordered)
        .tint(accent)
    }
}

/// The host sheet, then the guided player in room mode. Attached at the top of a
/// screen, not to the button, so the workout stays open when the button goes.
struct TrainTogetherHostFlow: ViewModifier {
    @Environment(AppSession.self) private var session
    @Binding var isPresented: Bool
    let day: ProgramDay?
    let exercises: [Exercise]
    let warmupText: String
    let warmupDuration: Int
    let accent: Color
    let lite: Bool
    let date: String
    /// Held until the host sheet has finished closing, so the workout can open.
    @State private var arrived: TrainTogetherRoom?
    @State private var opened: TrainTogetherRoom?

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $isPresented, onDismiss: {
                opened = arrived
                arrived = nil
            }) {
                if let day {
                    TrainTogetherHostSheet(
                        title: day.name,
                        plan: TrainTogether.Plan(
                            name: day.name, warmupText: warmupText, warmupDuration: warmupDuration,
                            exercises: exercises.map(TrainTogether.PlanExercise.init)
                        ),
                        accent: accent
                    ) { room in
                        arrived = room
                    }
                    .environment(session)
                }
            }
            .fullScreenCover(isPresented: Binding(
                get: { opened != nil },
                set: { open in if !open { opened = nil } }
            )) {
                if let day, let opened {
                    WorkoutPlayerView(
                        day: day,
                        exercises: exercises,
                        accent: accent,
                        lite: lite,
                        date: min(date, session.data.accountDay()),
                        warmupText: warmupText,
                        warmupDuration: warmupDuration,
                        room: opened
                    )
                    .environment(session)
                }
            }
            // The day's date is counted from the shared date, which a Sunday midnight would move a week on under an open workout.
            .onChange(of: opened != nil) { _, open in session.holdBrowsingDate(open) }
    }
}

/// Who is hosting, who is here, how to invite, and the room's switches.
struct TrainTogetherInviteCard: View {
    @State private var language = LanguageState.shared
    let room: TrainTogetherRoom
    let accent: Color
    /// Nil while the room is still choosing its workout, when there are no sets to share.
    var shareMySets: Binding<Bool>?
    @State private var showQR = false

    var body: some View {
        GlassCard(radius: 30, padding: 20) {
            VStack(alignment: .leading, spacing: 12) {
                Text(language.text(room.info.kind == .class ? "CLASS" : "TRAIN TOGETHER"))
                    .font(APEXFont.mono(10, weight: .bold))
                    .tracking(1.5)
                    .foregroundStyle(accent)
                Text(language.text(room.title))
                    .font(APEXFont.display(26, cap: 37))
                Text(startLine)
                    .font(APEXFont.body(13, weight: .semibold))
                    .foregroundStyle(APEXColor.secondaryInk)
                Text(peopleLine)
                    .font(APEXFont.body(13, weight: .semibold))
                    .accessibilityIdentifier("train-together-people")
                if room.needsRestReminder {
                    TrainTogetherRestReminder()
                }
                if room.isHost || room.info.kind == .friends {
                    invite
                }
                if room.info.kind == .friends, let shareMySets {
                    Toggle(language.text("Let the others see my sets"), isOn: shareMySets)
                        .font(APEXFont.body(13, weight: .semibold))
                }
                if room.info.kind == .friends, room.isHost {
                    Toggle(language.text("Everyone can control"), isOn: Binding(
                        get: { room.sharedControl },
                        set: { room.setSharedControl($0) }
                    ))
                    .font(APEXFont.body(13, weight: .semibold))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var startLine: String {
        let host = room.info.givenHostName ?? ""
        guard room.info.startsAt > room.serverNow.addingTimeInterval(60) else {
            return host.isEmpty ? language.text("Starting now") : language.format("With %@ · starting now", host)
        }
        let time = room.info.startsAt.formatted(.dateTime.weekday(.abbreviated).hour().minute().locale(language.language.locale))
        return host.isEmpty ? time : language.format("With %@ · %@", host, time)
    }

    private var peopleLine: String {
        guard room.showsNames else {
            return language.format("%d training", room.headcount)
        }
        let others = room.names
            .filter { $0.key != room.myUserID && $0.key != room.info.hostUserID }
            .map(\.value).sorted()
        if others.isEmpty { return language.text("Nobody else has joined yet") }
        return language.format("Here: %@", others.joined(separator: ", "))
    }

    private var invite: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text(room.info.code)
                    .font(APEXFont.mono(30, weight: .bold, cap: 40))
                    .tracking(3)
                    .foregroundStyle(accent)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("train-together-code-display")
                Spacer()
                Button {
                    showQR.toggle()
                } label: {
                    Image(systemName: "qrcode")
                        .frame(width: 42, height: 42)
                        .background(.white.opacity(0.7), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(language.text("Show QR code"))
                if let url = TrainTogether.shareURL(code: room.info.code) {
                    ShareLink(item: url, message: Text(language.format("Train with me in FITR MAX. Code %@", room.info.code))) {
                        Image(systemName: "square.and.arrow.up")
                            .frame(width: 42, height: 42)
                            .background(.white.opacity(0.7), in: Circle())
                    }
                    .accessibilityLabel(language.text("Share the invitation"))
                }
            }
            // The circles stay 42 points, so their symbols stop where they fill them.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            if showQR, let appURL = TrainTogether.appURL(code: room.info.code), let image = TrainTogetherQRCode.image(for: appURL.absoluteString) {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 180, height: 180)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel(language.text("QR code to join with the iPhone camera"))
            }
        }
    }
}

/// The room before Start: who is hosting, how to invite, and the exercises,
/// which a class follows card by card as the host swipes.
struct TrainTogetherLobby: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var language = LanguageState.shared
    let room: TrainTogetherRoom
    let exercises: [Exercise]
    let accent: Color
    @Binding var shareMySets: Bool
    @State private var page: Int?

    private var synced: Bool { room.info.kind == .class }

    var body: some View {
        VStack(spacing: 16) {
            TrainTogetherInviteCard(room: room, accent: accent, shareMySets: $shareMySets)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(Array(exercises.enumerated()), id: \.offset) { index, exercise in
                        card(exercise, focused: index == (page ?? room.focus))
                            .containerRelativeFrame(.horizontal)
                            .id(index)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $page)
            .scrollDisabled(synced && !room.isHost)
            // Large text needs three lines for a name and two for its sets.
            .frame(height: textSize >= .xxxLarge ? 390 : 300)
            .onChange(of: page) { _, index in
                if let index, synced, room.isHost { room.show(card: index) }
            }
            .onChange(of: room.focus) { _, focus in
                guard synced, !room.isHost, page != focus else { return }
                withAnimation(.smooth(duration: 0.45)) { page = focus }
            }
            .onAppear { page = room.focus }

            if room.canControl {
                Button {
                    room.send(.start)
                } label: {
                    Label(language.text("Start"), systemImage: "play.fill")
                }
                .buttonStyle(APEXPrimaryButtonStyle(color: accent))
                .accessibilityIdentifier("train-together-start")
            } else {
                Text(language.format("Waiting for %@ to start", room.info.shownHostName))
                    .font(APEXFont.body(13, weight: .semibold))
                    .foregroundStyle(APEXColor.secondaryInk)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private func card(_ exercise: Exercise, focused: Bool) -> some View {
        GlassCard(radius: 24, padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                if focused, let artwork = GuidedArtwork.movement(exercise) {
                    TimelineView(.animation) { context in
                        let repDuration = artwork.demonstrationSeconds(for: exercise) ?? PlayerTimeline.repDuration(exercise)
                        let previewDuration = artwork.poseCadence?.firstSide == nil ? repDuration : repDuration * 2
                        GuidedArtworkView(
                            artwork: artwork, exercise: exercise,
                            elapsed: context.date.timeIntervalSinceReferenceDate
                                .truncatingRemainder(dividingBy: previewDuration),
                            advancing: true
                        )
                    }
                    .frame(height: 190)
                } else {
                    GuidedPreviewPhoto(exercise: exercise, height: 190)
                }
                Text(language.text(exercise.name))
                    .font(APEXFont.display(19, cap: 26))
                    .lineLimit(textSize >= .xxxLarge ? nil : 2)
                Text(WorkoutDayView.prescription(exercise, sets: exercise.sets, language: language))
                    .font(APEXFont.mono(11))
                    .foregroundStyle(accent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(accent.opacity(focused && synced ? 0.5 : 0), lineWidth: 2)
        )
    }

}

/// The room's people count and sound switches in the player's header. Whoever
/// controls the room switches them for everyone; anyone else mutes their phone.
struct TrainTogetherHeaderButtons: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var language = LanguageState.shared
    let room: TrainTogetherRoom
    @Binding var muted: Bool
    let accent: Color

    var body: some View {
        Label("\(room.headcount)", systemImage: "person.2.fill")
            .font(APEXFont.mono(11, weight: .bold))
            .foregroundStyle(accent)
            .accessibilityLabel(language.format("%d training", room.headcount))
        if room.canControl {
            circle(room.state.voice ? "speaker.wave.2.fill" : "speaker.slash.fill",
                   label: room.state.voice ? "Turn the voice off for everyone" : "Turn the voice on for everyone") {
                room.send(.voice(!room.state.voice))
            }
            circle(room.state.sound ? "metronome.fill" : "metronome",
                   label: room.state.sound ? "Turn sounds off for everyone" : "Turn sounds on for everyone") {
                room.send(.sound(!room.state.sound))
            }
        } else {
            circle(muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                   label: muted ? "Unmute this phone" : "Mute this phone") {
                muted.toggle()
            }
        }
    }

    private func circle(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .padding(dynamicTypeSize.isAccessibilitySize ? 12 : 0)
                .frame(minWidth: 35, minHeight: 35)
                .background(.white.opacity(0.7), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(language.text(label))
    }
}

private struct TrainTogetherRestReminder: View {
    @State private var language = LanguageState.shared

    var body: some View {
        Label(language.text("Older versions of FITR MAX may use different rest times."), systemImage: "timer")
            .font(APEXFont.body(12, weight: .semibold, cap: 34))
            .foregroundStyle(APEXColor.amberDeep)
    }
}

/// Above the workout: who leads it, a way on if the host has gone, and why a
/// press did not go through.
struct TrainTogetherBanner: View {
    @State private var language = LanguageState.shared
    let room: TrainTogetherRoom
    let accent: Color
    let onCarryOn: () -> Void

    var body: some View {
        let host = room.info.givenHostName ?? ""
        if let error = room.lastError {
            Text(language.text(error.message))
                .font(APEXFont.body(12, weight: .semibold))
                .foregroundStyle(.orange)
                .frame(maxWidth: .infinity)
        }
        if room.needsRestReminder {
            TrainTogetherRestReminder()
        }
        if !room.isHost, let away = room.hostAwaySince, Date().timeIntervalSince(away) > 60 {
            Button(action: onCarryOn) {
                Label(host.isEmpty ? language.text("Carry on alone") : language.format("Carry on without %@", host),
                      systemImage: "figure.run")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(accent)
            .accessibilityIdentifier("train-together-carry-on")
        } else if !room.canControl {
            Text(host.isEmpty ? language.text("Following along") : language.format("Following %@", host))
                .font(APEXFont.mono(10, weight: .bold))
                .foregroundStyle(accent)
                .frame(maxWidth: .infinity)
        }
    }
}

/// On the rest card: a class host sees how many have logged the set just done;
/// friends see each other's last set when they chose to share it.
struct TrainTogetherRestLines: View {
    @State private var language = LanguageState.shared
    let room: TrainTogetherRoom
    let position: Int

    var body: some View {
        if room.isHost, room.info.kind == .class {
            let others = room.present.filter { $0.key != room.myUserID }
            let logged = others.filter { $0.value.logged >= position + 1 }.count
            Text(language.format("%d of %d logged", logged, others.count))
                .font(APEXFont.body(13, weight: .bold))
                .foregroundStyle(APEXColor.violet)
                .accessibilityIdentifier("train-together-logged")
        }
        if room.info.kind == .friends {
            let shared = room.present
                .filter { $0.key != room.myUserID }
                .compactMap { id, presence in presence.set.map { (id: id, name: room.names[id] ?? PersonName.shown(nil), set: $0) } }
                .sorted { ($0.name, $0.id.uuidString) < ($1.name, $1.id.uuidString) }
            ForEach(shared, id: \.id) { _, name, set in
                Text("\(name): \(line(set))")
                    .font(APEXFont.body(12, weight: .semibold))
                    .foregroundStyle(APEXColor.secondaryInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func line(_ set: TrainTogetherPresence.SharedSet) -> String {
        var parts = [language.text(set.exercise)]
        if let reps = set.reps {
            // The figure and its unit stay on one line.
            let load = set.kg.map { "\($0.formatted(.number.precision(.fractionLength(0...1)).locale(language.language.locale)))\u{00A0}kg" }
            parts.append(load.map { "\(reps) × \($0)" } ?? (reps == 1 ? language.text("1 rep") : language.format("%d reps", reps)))
        }
        if let rir = set.rir { parts.append(language.text("RIR") + "\u{00A0}\(rir)") }
        return parts.joined(separator: " · ")
    }
}

enum TrainTogetherQRCode {
    static func image(for text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let cgImage = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

import SwiftUI

/// What is on the heat, the soonest first. When something needs the person, the call takes its place: a photo of how it should look,
/// one thing to do, and two answers. The page and the card on the Simple page show the same.
struct CookTray: View {
    @Environment(\.plateLight) private var light
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var language = LanguageState.shared
    /// A clock somebody tapped because the food is ready before it.
    @State private var early: String?
    @State private var note: String?
    /// Its page of the guide is open.
    @State private var isNoteRead = false
    let table: CookTable
    let run: CookRun
    /// The page reads a call out and taps the hand. The card on the Simple page may lie under it and stays silent.
    var isSpoken = false

    private typealias Open = (open: CookRun.OpenCall, said: CookSign.Call)

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let now = CookClock.moment, all = table.calls(run), due = run.callNow(table.page, now)
            let call = all.first { $0.open == due }, shown = call ?? all.first { $0.said.id == early }
            Group {
                if let shown { face(shown, isDue: call != nil, now).id(shown.said.id) } else { clocks(all, now) }
            }
            .transition(.opacity)
            .animation(reduceMotion ? APEXMotion.calm : .snappy(duration: 0.35), value: shown?.said.id)
            .onChange(of: call?.said.id, initial: true) { _, id in
                guard isSpoken, id != nil, let said = call?.said else { return }
                UIAccessibility.post(notification: .announcement, argument: [said.food, said.title, said.look].filter { !$0.isEmpty }.joined(separator: ". "))
            }
            .sensoryFeedback(.warning, trigger: call?.said.id) { _, id in isSpoken && id != nil }
        }
        .task(id: isNoteRead ? nil : note) {
            guard note != nil, !isNoteRead else { return }
            do { try await Task.sleep(for: .seconds(6)) } catch { return }
            withAnimation(APEXMotion.calm) { note = nil }
        }
    }

    // MARK: - What is on

    private func clocks(_ all: [Open], _ now: Int) -> some View {
        // One line for each pan: what comes first there.
        let first = all.filter { each in all.first { $0.open.card == each.open.card }?.open == each.open }
        return VStack(alignment: .leading, spacing: 10) {
            if let note { PlateLine(symbol: "bell", text: note, topic: "stove_learns", isRead: $isNoteRead).transition(.opacity) }
            ForEach(first, id: \.said.id) { each in
                Button { early = each.said.id } label: { clock(each.said, CookRun.minutes(until: each.open.at, now)) }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("cook-clock-\(each.open.card)")
            }
        }
    }

    private func clock(_ said: CookSign.Call, _ minutes: Int) -> some View {
        HStack(spacing: 12) {
            if let photo = said.photo { CookPicture(name: photo, radius: 13, ratio: 1, width: 66).frame(width: 44, height: 44) }
            VStack(alignment: .leading, spacing: 1) {
                Text(said.food.isEmpty ? said.title : said.food).font(APEXFont.body(16, weight: .semibold, cap: 30)).foregroundStyle(PlateColor.text)
                if !said.food.isEmpty { Text(said.title).font(APEXFont.body(14, weight: .medium, cap: 28)).foregroundStyle(PlateColor.soft) }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(language.format("%d min", minutes).unbroken)
                .font(APEXFont.display(21, cap: 32))
                .monospacedDigit()
                .contentTransition(reduceMotion ? .identity : .numericText(value: Double(minutes)))
                .foregroundStyle(light.tint)
                .fixedSize()
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    // MARK: - The call

    private func face(_ each: Open, isDue: Bool, _ now: Int) -> some View {
        let said = each.said, isLarge = textSize.isAccessibilitySize
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                if let photo = said.photo {
                    CookPicture(name: photo, radius: 20, ratio: 1, width: 160).frame(width: isLarge ? 64 : 104, height: isLarge ? 64 : 104)
                }
                VStack(alignment: .leading, spacing: 3) {
                    if !said.food.isEmpty { Text(said.food).font(APEXFont.body(15, weight: .bold, cap: 28)).foregroundStyle(light.tint) }
                    Text(said.title).font(APEXFont.display(22, cap: 32)).foregroundStyle(PlateColor.text)
                    if !isLarge { words(said, isDue) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if isLarge { words(said, isDue) }
            StackingRow(spacing: 10) {
                Button { answer(each, isDone: true) } label: { Text(said.yes).frame(minHeight: 40) }
                    .buttonStyle(PlateButton(isWide: true))
                    .accessibilityIdentifier("cook-yes")
                if isDue, let no = said.no {
                    Button { answer(each, isDone: false) } label: { Text(no).frame(minHeight: 40) }
                        .buttonStyle(PlateButton(isMain: false, isWide: true))
                        .accessibilityIdentifier("cook-no")
                } else if !isDue {
                    Button { early = nil } label: { Text(language.text("Back")).frame(minHeight: 40) }
                        .buttonStyle(PlateButton(isMain: false, isWide: true))
                        .accessibilityIdentifier("cook-back")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("cook-call")
    }

    private func words(_ said: CookSign.Call, _ isDue: Bool) -> some View {
        Text(isDue && said.isLate(CookClock.now) ? said.late : said.look)
            .font(APEXFont.body(15.5, weight: .medium, cap: 30))
            .foregroundStyle(PlateColor.words)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func answer(_ each: Open, isDone: Bool) {
        early = nil
        CookStove.shared.answer(table.page, card: each.open.card, call: each.open.call, isDone: isDone, now: CookClock.now)
        let more = table.page.cards[each.open.card].start?.more ?? 0
        note = isDone ? nil : table.say("again", more)
        if let note { UIAccessibility.post(notification: .announcement, argument: note) }
    }
}

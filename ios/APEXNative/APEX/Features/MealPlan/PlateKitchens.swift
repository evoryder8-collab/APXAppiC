import SwiftUI

/// Regions first, then the kitchens in one. A tap shows a kitchen. "Add another kitchen" lets more than one stay on, and the first
/// counts most.
struct PlateKitchens: View {
    @Environment(\.plateLight) private var light
    @State private var language = LanguageState.shared
    @State private var region: String?
    @State private var isAdding = false
    let kitchens: [Cookbook.Kitchen]
    let words: Cookbook.Words
    let chosen: [String]
    let choose: ([String]) -> Void

    static let pure = "pure"

    private var open: String { region ?? kitchens.first { $0.id == chosen.first }?.region ?? Self.pure }

    /// Pure in front, the others as the cookbook has them.
    static func regions(_ kitchens: [Cookbook.Kitchen]) -> [String] {
        kitchens.reduce(into: [pure]) { if !$0.contains($1.region) { $0.append($1.region) } }
    }

    /// What is chosen after a tap on one kitchen.
    static func tapped(_ id: String, _ chosen: [String], isAdding: Bool) -> [String] {
        if id == pure || chosen.first == pure { return [id] } // Pure stands alone
        guard isAdding else { return [id] + (chosen.contains(id) ? chosen : Array(chosen.dropFirst())).filter { $0 != id } }
        guard chosen.contains(id) else { return chosen + [id] }
        return chosen.count > 1 ? chosen.filter { $0 != id } : chosen
    }

    var body: some View {
        VStack(spacing: 6) {
            FlowLayout(spacing: 18, lineSpacing: 0, isCentred: true) {
                ForEach(Self.regions(kitchens), id: \.self) { each in
                    Button { show(each) } label: {
                        Text(words.regions[each] ?? each)
                            .font(APEXFont.body(16, weight: .semibold, cap: 32))
                            .foregroundStyle(each == open ? PlateColor.text : PlateColor.soft)
                            .padding(.horizontal, 2)
                            .frame(minHeight: 44)
                            .overlay(alignment: .bottom) {
                                Capsule().fill(light.glow).frame(height: 3).padding(.bottom, 6).opacity(each == open ? 1 : 0)
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(each == open ? .isSelected : [])
                    .accessibilityIdentifier("plate-region-\(each)")
                }
            }
            if open != Self.pure {
                FlowLayout(isCentred: true) {
                    ForEach(kitchens.filter { $0.region == open }) { each in
                        let place = chosen.firstIndex(of: each.id)
                        Button { choose(Self.tapped(each.id, chosen, isAdding: isAdding)) } label: {
                            HStack(spacing: 6) {
                                if let place, chosen.count > 1 { Text("\(place + 1)").bold().monospacedDigit() }
                                Text(words.kitchens[each.id] ?? each.id)
                            }
                        }
                        .buttonStyle(PlateChip(isChosen: place != nil))
                        .accessibilityAddTraits(place != nil ? .isSelected : [])
                        .accessibilityIdentifier("plate-kitchen-\(each.id)")
                    }
                }
            }
            if chosen.first != Self.pure {
                VStack(spacing: 0) {
                    if isAdding || chosen.count > 1 {
                        Text(isAdding ? language.text("Tap all you like. The first one counts most.") : mostly)
                            .font(APEXFont.body(14, weight: .medium, cap: 30))
                            .foregroundStyle(PlateColor.soft)
                            .multilineTextAlignment(.center)
                            .padding(.top, 8)
                    }
                    Button(language.text(isAdding ? "Done" : "Add another kitchen")) { isAdding.toggle() }
                        .buttonStyle(PlateLink())
                        .accessibilityIdentifier("plate-add-kitchen")
                }
            }
        }
        .frame(maxWidth: .infinity)
        .sensoryFeedback(.selection, trigger: chosen)
    }

    private var mostly: String {
        let names = chosen.map { words.kitchens[$0] ?? $0 }
        return language.format("Mostly %1$@, then %2$@", names[0], PlateSay(words: words).list(Array(names.dropFirst())))
    }

    /// A region opens with its first kitchen, unless one of them is on already or more are being gathered.
    private func show(_ next: String) {
        region = next
        guard next == Self.pure || !isAdding, !kitchens.contains(where: { $0.region == next && chosen.contains($0.id) }),
              let first = kitchens.first(where: { $0.region == next }) else { return }
        choose([first.id])
    }
}

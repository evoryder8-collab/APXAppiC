import SwiftUI

struct FoodFavouriteButton: View {
    @State private var language = LanguageState.shared
    let id: String
    let foodName: String
    let isFavourite: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isFavourite ? "star.fill" : "star")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(isFavourite ? APEXColor.amber : APEXColor.secondaryInk)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(language.text("Toggle favourite") + " · " + foodName)
        .accessibilityAddTraits(isFavourite ? .isSelected : [])
        .accessibilityIdentifier("food-favourite-\(id)")
    }
}

struct FoodSearchRequest: Sendable {
    fileprivate let generation: UInt64
}

@MainActor
final class FoodSearchRequestGate {
    private var generation: UInt64 = 0

    func begin() -> FoodSearchRequest {
        generation &+= 1
        return FoodSearchRequest(generation: generation)
    }

    func clear() {
        generation &+= 1
    }

    func canPublish(_ request: FoodSearchRequest, taskIsCancelled: Bool) -> Bool {
        taskIsCancelled == false && request.generation == generation
    }

    func isCurrent(_ request: FoodSearchRequest) -> Bool {
        request.generation == generation
    }
}

/// The meal entry point and its focused search field share the same outline.
struct FoodSearchField<Content: View>: View {
    var focused = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(focused ? APEXColor.amberDeep : APEXColor.secondaryInk)
                .accessibilityHidden(true)
            content()
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
        .background(.white, in: shape)
        .overlay {
            shape.strokeBorder(focused ? APEXColor.amberDeep : APEXColor.secondaryInk.opacity(0.45),
                               lineWidth: focused ? 1.8 : 1)
                .allowsHitTesting(false)
        }
        .shadow(color: APEXColor.ink.opacity(0.07), radius: 6, y: 3)
        .contentShape(shape)
    }
}

struct FoodMemorySearchBar: View {
    @Binding var query: String
    @FocusState.Binding var isFocused: Bool
    let placeholder: String
    let onSearch: () -> Void

    var body: some View {
        FoodSearchField(focused: isFocused) {
            TextField(placeholder, text: $query)
                .textFieldStyle(.plain)
                .focused($isFocused)
                .font(APEXFont.body(15))
                .foregroundStyle(APEXColor.ink)
                .tint(APEXColor.amberDeep)
                .frame(minHeight: 48)
                .textInputAutocapitalization(.never)
                // The search forgives typing errors itself, and the keyboard would "correct" the names of brands.
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit(onSearch)
                .accessibilityIdentifier("food-memory-search")
                .padding(.trailing, query.isEmpty ? 0 : 54) // the place of the button
        }
        .onTapGesture { isFocused = true }
        // In front of the box, not in it: a box that takes taps also took some that were meant for its button.
        .overlay(alignment: .trailing) {
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(APEXColor.secondaryInk.opacity(0.7))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
                .padding(.trailing, 14)
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 12)
    }
}

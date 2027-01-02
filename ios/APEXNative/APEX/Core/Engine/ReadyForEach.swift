import SwiftUI

extension ForEach where Data == Range<Int>, ID == Int, Content: View {
    /// For every list inside a `ViewThatFits`. It asks for its choices while it measures, and during an animation SwiftUI measures on a
    /// thread of its own. The closure of an ordinary `ForEach` belongs to the main actor, so the app stopped there (2 January 2027).
    /// Here every view is made before anything is measured.
    init<Value>(ready values: some Sequence<Value>, @ViewBuilder content: (Value) -> Content) {
        nonisolated(unsafe) let made = values.map(content) // nobody writes to it
        self.init(made.indices, id: \.self) { @Sendable in made[$0] }
    }
}

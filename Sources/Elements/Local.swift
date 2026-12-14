import SwiftUI

/// Stand-in for `@State`: with Command Line Tools only, the SwiftUI `@State` macro plugin is missing,
/// so views keep local state in a `@StateObject private var x = Local(value)` and read/write `x.value`.
final class Local<T>: ObservableObject {
    @Published var value: T
    init(_ value: T) { self.value = value }
}

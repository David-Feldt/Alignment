import SwiftUI

/// The package builds for macOS too so the logic can be unit-tested with
/// `swift test`. A handful of SwiftUI modifiers are iOS-only, so they're
/// funnelled through these shims rather than scattering `#if os(iOS)` through
/// the view code.
extension View {
    /// The masthead is the title, so the bar itself is hidden.
    @ViewBuilder
    func hiddenNavigationBar() -> some View {
        #if os(iOS)
        toolbar(.hidden, for: .navigationBar)
        #else
        self
        #endif
    }

    @ViewBuilder
    func inlineNavigationTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}

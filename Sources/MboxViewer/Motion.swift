import AppKit
import SwiftUI

/// Every animation in the app comes from here, so timing stays consistent and Reduce Motion applies everywhere.
/// Under Reduce Motion nothing moves or scales: changes fade, and counts and progress jump.
/// Not animated on purpose: search results, the message list and the reader page (speed wins).
enum Motion {
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Small state flips: a chip turning on, a symbol swap, a hover pill.
    static var quick: Animation { .snappy(duration: 0.15) }
    /// Something appearing or leaving: the find bar, status items, the drop target.
    static var ui: Animation { .smooth(duration: 0.25) }
    /// Counts rolling to a new number.
    static var numberRoll: Animation? { reduced ? nil : .snappy(duration: 0.2) }
    /// A progress bar following its value.
    static var progress: Animation? { reduced ? nil : .linear(duration: 0.2) }

    /// Rises a few points into place while fading in (bars at the bottom of a pane).
    static var rise: AnyTransition {
        reduced ? .opacity : .opacity.combined(with: .offset(y: Space.sm))   // grid: ok transition travel
    }
    /// Grows slightly into place while fading in (a centered target or pill).
    static var pop: AnyTransition { reduced ? .opacity : .opacity.combined(with: .scale(scale: 0.96)) }
}

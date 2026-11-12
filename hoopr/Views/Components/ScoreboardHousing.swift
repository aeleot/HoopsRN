import SwiftUI

/// A screen set into a card's bezel: the housing Home's "Your game" grid and
/// the month popup's grid both draw on, so they are the identical object and
/// not copies that could drift (2026-10-05, the user's design — it carried the
/// rotating stats scoreboard and the month tile until the Home redesign of
/// 2026-11-11 replaced those).
///
/// `fillsHeight` stretches the screen to the height it is given, for a
/// housing laid beside a taller one.
struct ScoreboardHousing<Content: View>: View {
    var fillsHeight = false
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(ScoreboardMetrics.screenPadding)
            .frame(maxWidth: .infinity, maxHeight: fillsHeight ? .infinity : nil, alignment: .topLeading)
            .background { ScoreboardScreen() }
            .clipShape(RoundedRectangle(cornerRadius: ScoreboardMetrics.screenCornerRadius, style: .continuous))
            .padding(ScoreboardMetrics.bezel)
            .frame(maxHeight: fillsHeight ? .infinity : nil)
            .cardChrome()
    }
}

/// The screen: near-black in dark mode and pale in light, with a faint grid
/// of unlit LEDs. Drawn once per size — nothing on it animates. Decorative:
/// hidden from VoiceOver, and it never takes a touch.
struct ScoreboardScreen: View {
    var body: some View {
        Canvas { context, size in
            let pitch = ScoreboardMetrics.dotPitch
            let diameter = ScoreboardMetrics.dotDiameter
            var dots = Path()
            var y = pitch / 2
            while y < size.height {
                var x = pitch / 2
                while x < size.width {
                    dots.addEllipse(in: CGRect(x: x - diameter / 2, y: y - diameter / 2, width: diameter, height: diameter))
                    x += pitch
                }
                y += pitch
            }
            context.fill(dots, with: .color(.hooprScoreboardDot))
        }
        .background(Color.hooprScoreboardScreen)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The housing's geometry. `RunCalendarMetrics` measures the popup's grid
/// against `innerWidth`.
nonisolated enum ScoreboardMetrics {
    /// The card's rim around the screen.
    static let bezel: CGFloat = 6
    /// Concentric with the card's corner.
    static let screenCornerRadius: CGFloat = CardChrome.cornerRadius - bezel
    /// Inside the screen, around the content. `Spacing.lg`.
    static let screenPadding: CGFloat = 16

    /// The unlit LEDs.
    static let dotPitch: CGFloat = 4
    static let dotDiameter: CGFloat = 1.6

    /// The width the content has inside a card `cardWidth` wide: less the
    /// bezel and the screen's padding on each side.
    static func innerWidth(cardWidth: CGFloat) -> CGFloat {
        cardWidth - (bezel + screenPadding) * 2
    }
}

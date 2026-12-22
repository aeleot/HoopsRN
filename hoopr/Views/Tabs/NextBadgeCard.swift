import SwiftUI

/// The "Next badge" card (the Home redesign, 2026-11-11; on the Profile tab's
/// Goals pane since 2026-11-27): the badge you're closest to, how far off it
/// is, and the ones you already have.
///
/// - **Header:** "Next badge" opposite "All badges ›", which opens
///   `BadgesSheet`.
/// - **The badge:** its symbol in the brand accent, its name, and "6 more
///   courts to go" under it, over a track filled to the fraction done.
/// - **Earned so far:** a wrapping row of capsules, a check and a name each.
///   Nothing when none is earned yet — a brand-new account sees "First run"
///   alone, which is the nudge the card is for.
///
/// **Once every badge is earned** the header reads "Badges" and the body says
/// so; the chips stay. Everything is derived (`Badge`), so the card never
/// waits on a read of its own.
struct NextBadgeCard: View {
    let progress: [BadgeProgress]
    let onOpenAll: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Flipped on appear: the track fills to where you are rather than being
    /// there already. A still frame under Reduce Motion.
    @State private var appeared = false

    private var next: BadgeProgress? { BadgeProgress.next(in: progress) }
    private var earned: [BadgeProgress] { BadgeProgress.earned(in: progress) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            if let next {
                nextBadge(next)
                    .padding(.top, Spacing.sm)
                track(next)
                    .padding(.top, Spacing.md)
            } else {
                allEarned
                    .padding(.top, Spacing.sm)
            }

            if !earned.isEmpty {
                chips
                    .padding(.top, Spacing.lg)
            }
        }
        .padding(Spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardChrome()
        .animation(Motion.animation(.swap, reduceMotion: reduceMotion), value: progress)
        .onAppear { appeared = true }
        // A badge crossing the line while you're looking gets a tap, the
        // way a confirmed run does — never on the first draw.
        .sensoryFeedback(.success, trigger: earned.count) { old, new in new > old }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: Spacing.md) {
            Text(next == nil ? "Badges" : "Next badge")
                .hooprType(.label)
                .foregroundStyle(Color.hooprBrandAccent)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: Spacing.sm)

            Button(action: onOpenAll) {
                HStack(spacing: Spacing.xs) {
                    Text("All badges")
                    Image(systemName: "chevron.right")
                        .imageScale(.small)
                }
                .hooprType(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Color.hooprBrandAccent)
                .lineLimit(1)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.hooprPress)
            .accessibilityLabel("All badges")
            .accessibilityHint("Opens every badge and your progress")
        }
    }

    private func nextBadge(_ next: BadgeProgress) -> some View {
        HStack(alignment: .center, spacing: Spacing.md) {
            BadgeMedallion(symbol: next.badge.symbol, isEarned: false)

            VStack(alignment: .leading, spacing: Spacing.hairline) {
                Text(next.badge.name)
                    .hooprType(.headline)
                    .foregroundStyle(Color.hooprPrimaryText)
                    .fixedSize(horizontal: false, vertical: true)

                Text(next.remainingText)
                    .hooprType(.caption)
                    .foregroundStyle(Color.hooprSecondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(next.badge.name), \(next.countText), \(next.remainingText.lowercased())")
    }

    /// A thin track, filled to the fraction done. Decorative: the line above
    /// says the number. Nothing at all at zero — a sliver there read as "1%".
    private func track(_ next: BadgeProgress) -> some View {
        BadgeTrack(fraction: appeared ? next.fraction : 0, height: 8)
            .animation(Motion.animation(.move, reduceMotion: reduceMotion).delay(0.1), value: appeared)
            .accessibilityHidden(true)
    }

    private var allEarned: some View {
        HStack(alignment: .center, spacing: Spacing.md) {
            BadgeMedallion(symbol: "medal.fill", isEarned: true)

            Text("You've earned every badge")
                .hooprType(.headline)
                .foregroundStyle(Color.hooprPrimaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The earned badges, wrapping. One VoiceOver element: "Earned: Regular,
    /// Veteran, Explorer, Host."
    private var chips: some View {
        FlowLayout(spacing: Spacing.sm, lineSpacing: Spacing.sm) {
            ForEach(earned) { item in
                HStack(spacing: Spacing.xs) {
                    Image(systemName: "checkmark")
                        .fontWeight(.bold)
                        .foregroundStyle(Color.hooprBrandAccent)
                    Text(item.badge.name)
                        .foregroundStyle(Color.hooprPrimaryText)
                }
                .hooprType(.caption)
                .fontWeight(.semibold)
                .lineLimit(1)
                .padding(.horizontal, Spacing.md)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.hooprFill))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Earned: " + earned.map(\.badge.name).joined(separator: ", "))
    }
}

/// A badge's symbol on a round ground — the card's and the sheet's one
/// picture of a badge, so an earned and an unearned one read the same way
/// everywhere: the brand wash under an accent glyph for one that's lit (or
/// the one being worked toward), the plain fill under a secondary glyph for
/// one still dark. Decorative; the text beside it says which badge.
struct BadgeMedallion: View {
    let symbol: String
    let isEarned: Bool
    /// `true` for the card's next badge: lit like an earned one, since it's
    /// the badge in play.
    var isLit: Bool { isEarned || lit }
    var lit = true
    var diameter: CGFloat = 48

    var body: some View {
        Circle()
            .fill(isLit ? Color.hooprBrandWash : Color.hooprFill)
            .frame(width: diameter, height: diameter)
            .overlay {
                Image(systemName: symbol)
                    .hooprFont(diameter * 0.44, weight: .semibold, maximumSize: diameter * 0.6)
                    .foregroundStyle(isLit ? Color.hooprBrandAccent : Color.hooprSecondaryText)
            }
            .accessibilityHidden(true)
    }
}

/// A capsule track filled to `fraction` — the card's and the sheet's progress
/// bar. Empty at zero, never a sliver.
struct BadgeTrack: View {
    let fraction: Double
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.hooprFill)
                if fraction > 0 {
                    Capsule()
                        .fill(Color.hooprBrandAccent)
                        .frame(width: max(height, proxy.size.width * min(1, fraction)))
                }
            }
        }
        .frame(height: height)
    }
}

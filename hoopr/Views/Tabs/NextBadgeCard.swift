import SwiftUI

/// Home's "Next badge" card (the Home redesign, 2026-11-11): the badge you're
/// closest to, how far off it is, and the ones you already have.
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
            Image(systemName: next.badge.symbol)
                .hooprFont(34, weight: .semibold, maximumSize: 48)
                .foregroundStyle(Color.hooprBrandAccent)
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)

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
    /// says the number.
    private func track(_ next: BadgeProgress) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.hooprFill)
                Capsule()
                    .fill(Color.hooprBrandAccent)
                    .frame(width: max(8, proxy.size.width * next.fraction))
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }

    private var allEarned: some View {
        HStack(alignment: .center, spacing: Spacing.md) {
            Image(systemName: "medal.fill")
                .hooprFont(34, weight: .semibold, maximumSize: 48)
                .foregroundStyle(Color.hooprBrandAccent)
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)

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

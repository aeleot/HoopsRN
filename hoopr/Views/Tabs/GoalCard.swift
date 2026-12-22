import SwiftUI

/// Home's goals card (2026-11-27, at the user's request — it replaced
/// `ThisWeekCard` on Home, which "just did not flow": five rows of goal menu,
/// headline, segmented bar, counts, streak and a day strip).
///
/// **One line and a bar** (cleanup, 2026-11-27): "0 of 1 run this week"
/// with a chevron opposite, over a progress bar that is decoration — the
/// numbers already say it, so the bar is hidden from VoiceOver.
///
/// The "Goals" heading is Home's, drawn *outside* the card in the secondary
/// colour like "Tonight nearby" and "Your game"; it was an orange label
/// inside the card beside an orange "See my goals ›" link, two oranges
/// competing where one tappable thing needed none. The line used to read
/// "1 run this week … 0 of 1", saying the goal twice; it is one phrase now.
///
/// The whole card is one button into the Goals pane of the Profile tab, where
/// the goal is set and the week's detail, the streak and the badges live. The
/// chevron is the cue, as it is on every Home card that goes somewhere.
struct GoalCard: View {
    let done: Int
    let goal: Int
    let onSeeGoals: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The bar fills in from empty once, on appear; a still frame under
    /// Reduce Motion.
    @State private var appeared = false

    var body: some View {
        Button(action: onSeeGoals) {
            VStack(alignment: .leading, spacing: Spacing.md) {
                goalRow
                GoalProgressBar(fraction: appeared ? Self.fraction(done: done, goal: goal) : 0)
                    .animation(Motion.animation(.move, reduceMotion: reduceMotion), value: appeared)
                    .animation(Motion.animation(.move, reduceMotion: reduceMotion), value: done)
                    .accessibilityHidden(true)
            }
            .padding(Spacing.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardChrome()
            .contentShape(Rectangle())
        }
        .buttonStyle(.hooprPress)
        .onAppear { appeared = true }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spokenSummary(done: done, goal: goal))
        .accessibilityHint("Opens your goals")
        .accessibilityAddTraits(.isButton)
    }

    private var goalRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                if Self.isMet(done: done, goal: goal) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.hooprBrandAccent)
                }
                progressLine
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "chevron.right")
                .hooprFont(15, weight: .semibold, maximumSize: 22)
                .foregroundStyle(Color.hooprSecondaryText)
        }
        .hooprType(.headline)
    }

    /// "**1 of 2** runs this week": where you stand in the primary colour, the
    /// goal it's measured against in the secondary.
    private var progressLine: some View {
        let count = Text("\(done) of \(goal)")
            .foregroundStyle(Color.hooprPrimaryText)
            .monospacedDigit()
        let rest = Text(" " + Self.unitPhrase(goal: goal))
            .foregroundStyle(Color.hooprSecondaryText)
        return Text("\(count)\(rest)")
            .hooprNumericTransition(text: Self.progressText(done: done, goal: goal))
    }

    // MARK: - Words and numbers

    /// "1 run this week", "2 runs this week".
    nonisolated static func goalTitle(goal: Int) -> String {
        "\(goal) \(unitPhrase(goal: goal))"
    }

    /// The words after the count — plural by the goal, since that's the noun
    /// the count is "of": "0 of 1 run", "1 of 2 runs".
    nonisolated static func unitPhrase(goal: Int) -> String {
        goal == 1 ? "run this week" : "runs this week"
    }

    /// The card's one line: "0 of 1 run this week", "1 of 2 runs this week".
    nonisolated static func progressText(done: Int, goal: Int) -> String {
        "\(done) of \(goal) \(unitPhrase(goal: goal))"
    }

    /// How full the bar is: done over goal, never past full and never
    /// negative. A goal of zero can't come out of `WeeklyGoalStore`, but the
    /// card doesn't divide by it either way.
    nonisolated static func fraction(done: Int, goal: Int) -> Double {
        guard goal > 0 else { return 0 }
        return min(max(Double(done) / Double(goal), 0), 1)
    }

    nonisolated static func isMet(done: Int, goal: Int) -> Bool {
        goal > 0 && done >= goal
    }

    /// What VoiceOver reads for the whole card.
    nonisolated static func spokenSummary(done: Int, goal: Int) -> String {
        let base = "Goals. \(goalTitle(goal: goal)), \(done) of \(goal) done"
        return isMet(done: done, goal: goal) ? base + ", goal met" : base
    }
}

/// The goal card's bar: one continuous track filled to `fraction`. Empty at
/// zero rather than a sliver, so "nothing yet" reads as nothing.
private struct GoalProgressBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.hooprFill)
                Capsule()
                    .fill(Color.hooprBrandAccent)
                    .frame(width: fraction <= 0 ? 0 : max(10, proxy.size.width * fraction))
            }
        }
        .frame(height: 10)
    }
}

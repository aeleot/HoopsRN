import SwiftUI

/// The "This week" card (the Home redesign, 2026-11-11 — it replaced the
/// rotating scoreboard's "Done this week" panel and the month tile). On the
/// Profile tab's Goals pane since 2026-11-27; Home shows `GoalCard` instead.
///
/// Five rows, in this order:
///
/// 1. **"This week"** opposite the goal — a menu, "Goal 2 a week ›", that
///    sets how many runs a week you're aiming for. On this device only
///    (`WeeklyGoalStore`).
/// 2. **"1 of 2 runs done"** — the week's one number, on one line.
/// 3. **A bar, one segment per run of the goal**: done ones filled, booked ones
///    ringed and striped, the rest an empty track.
/// 4. **"1 done · 1 booked"** opposite the streak.
/// 5. **A Monday-to-Sunday strip**: a filled day is done, a ringed day is
///    booked, today is bold and underlined. The whole strip is one button that
///    opens the month popup.
///
/// The week is your local week by scheduled day (`WeekProgress`); the streak
/// is the profile's, on its own UTC calendar.
struct ThisWeekCard: View {
    let week: WeekProgress
    let goal: Int
    let streak: Int
    let onSetGoal: (Int) -> Void
    let onOpenMonth: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Flipped on appear: the bar's filled segments grow in from the leading
    /// edge, one after another, rather than being there already — the one
    /// moment the card draws attention to the number. A still frame under
    /// Reduce Motion.
    @State private var appeared = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            headline
                .padding(.top, Spacing.sm)

            progressBar
                .padding(.top, Spacing.md)

            caption
                .padding(.top, Spacing.sm)

            strip
                .padding(.top, Spacing.lg)
        }
        .padding(Spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardChrome()
        .onAppear { appeared = true }
        // A tick when the goal changes, as a picker gives.
        .sensoryFeedback(.selection, trigger: goal)
    }

    // MARK: - Rows

    private var header: some View {
        HStack(alignment: .center, spacing: Spacing.md) {
            Text("This week")
                .hooprType(.label)
                .foregroundStyle(Color.hooprBrandAccent)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: Spacing.sm)

            goalMenu
        }
    }

    /// A menu rather than a sheet: picking a number is one decision, and the
    /// menu is the smallest thing that holds seven choices.
    private var goalMenu: some View {
        Menu {
            Picker("Weekly goal", selection: Binding(get: { goal }, set: onSetGoal)) {
                ForEach(Array(WeeklyGoalStore.range), id: \.self) { value in
                    Text(value == 1 ? "1 run a week" : "\(value) runs a week").tag(value)
                }
            }
        } label: {
            HStack(spacing: Spacing.xs) {
                Text("Goal \(goal) a week")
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
        .accessibilityLabel("Weekly goal, \(goal == 1 ? "1 run" : "\(goal) runs") a week")
        .accessibilityHint("Changes your goal")
    }

    /// One line wherever it fits — every default and large size. At the
    /// accessibility sizes, where "1 of 2" alone can fill the card, the unit
    /// drops under the number rather than the number breaking or clipping.
    private var headline: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                headlineNumber
                headlineUnit
            }
            .fixedSize(horizontal: true, vertical: false)

            VStack(alignment: .leading, spacing: Spacing.xs) {
                headlineNumber
                headlineUnit
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(week.done) of \(goal) \(WeekProgress.headlineUnit(goal: goal)) this week")
    }

    private var headlineNumber: some View {
        Text("\(week.done) of \(goal)")
            .hooprType(.display)
            .monospacedDigit()
            .foregroundStyle(Color.hooprPrimaryText)
            .hooprNumericTransition(text: "\(week.done) of \(goal)")
            .lineLimit(1)
    }

    private var headlineUnit: some View {
        Text(WeekProgress.headlineUnit(goal: goal))
            .hooprType(.subhead)
            .foregroundStyle(Color.hooprSecondaryText)
            .lineLimit(1)
    }

    private var progressBar: some View {
        HStack(spacing: 6) {
            ForEach(Array(WeekProgress.segments(done: week.done, booked: week.booked, goal: goal).enumerated()), id: \.offset) { index, segment in
                WeekSegment(segment: segment)
                    // The empty track is the ground; only a filled segment
                    // grows in, each a beat after the last.
                    .scaleEffect(x: segment == .open || appeared ? 1 : 0, anchor: .leading)
                    .animation(
                        Motion.animation(.move, reduceMotion: reduceMotion).delay(Double(index) * 0.08),
                        value: appeared
                    )
            }
        }
        .frame(height: 10)
        .accessibilityHidden(true)
    }

    /// The counts opposite the streak — on one line where both fit, the
    /// streak under the counts where they don't (the accessibility sizes,
    /// where the counts were breaking a word a line).
    private var caption: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
                captionText.fixedSize()
                Spacer(minLength: Spacing.sm)
                streakLine
            }

            VStack(alignment: .leading, spacing: Spacing.xs) {
                captionText
                streakLine
            }
        }
    }

    private var captionText: some View {
        Text(WeekProgress.caption(done: week.done, booked: week.booked))
            .hooprType(.caption)
            .foregroundStyle(Color.hooprSecondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var streakLine: some View {
        if let streakText = WeekProgress.streakText(streak) {
            HStack(spacing: Spacing.xs) {
                Image(systemName: "flame.fill")
                    .foregroundStyle(Color.hooprBrandAccent)
                Text(streakText)
                    .foregroundStyle(Color.hooprPrimaryText)
            }
            .hooprType(.caption)
            .fontWeight(.semibold)
            .lineLimit(1)
            .fixedSize()
            .accessibilityElement(children: .combine)
        }
    }

    /// One button, the whole strip — the month popup is where the days are
    /// told apart. VoiceOver hears the days with something on them.
    private var strip: some View {
        Button(action: onOpenMonth) {
            HStack(spacing: Spacing.xs) {
                ForEach(week.days) { day in
                    WeekDayColumn(day: day)
                        .frame(maxWidth: .infinity)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.hooprPress)
        .accessibilityLabel(WeekProgress.spokenStrip(week.days))
        .accessibilityHint("Opens the month")
    }
}

/// One segment of the week's bar.
private struct WeekSegment: View {
    let segment: WeekProgress.Segment

    var body: some View {
        let shape = Capsule()
        switch segment {
        case .done:
            shape.fill(Color.hooprBrandAccent)
        case .booked:
            shape
                .fill(Color.hooprBrandAccent.opacity(0.18))
                .overlay { BookedStripes().clipShape(shape) }
                .overlay { shape.strokeBorder(Color.hooprBrandAccent, lineWidth: 2) }
        case .open:
            shape.fill(Color.hooprFill)
        }
    }
}

/// Diagonal stripes for a booked segment — a run that's on, not yet done.
private struct BookedStripes: View {
    var body: some View {
        Canvas { context, size in
            var path = Path()
            let pitch: CGFloat = 6
            var x: CGFloat = -size.height
            while x < size.width {
                path.move(to: CGPoint(x: x, y: size.height))
                path.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += pitch
            }
            context.stroke(path, with: .color(Color.hooprBrandAccent.opacity(0.45)), lineWidth: 2)
        }
        .allowsHitTesting(false)
    }
}

/// A day of the strip: its initial over its date in a circle.
private struct WeekDayColumn: View {
    let day: WeekProgress.Day

    var body: some View {
        VStack(spacing: 6) {
            Text(day.initial)
                .hooprType(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(Color.hooprSecondaryText)

            Text("\(day.dayNumber)")
                .hooprFont(15, weight: day.isToday ? .heavy : .semibold, maximumSize: 20)
                .monospacedDigit()
                .underline(day.isToday)
                .foregroundStyle(numberColor)
                .frame(width: 36, height: 36)
                .background { circle }
        }
    }

    private var numberColor: Color {
        switch day.state {
        // Black on the brand orange — the pairing every filled orange uses
        // (`hooprOnBrand`, asserted in `ThemeContrastTests`).
        case .done: return .hooprOnBrand
        case .booked: return .hooprBrandAccent
        case .open: return .hooprSecondaryText
        }
    }

    @ViewBuilder
    private var circle: some View {
        switch day.state {
        case .done:
            Circle().fill(Color.hooprOrange)
        case .booked:
            Circle().strokeBorder(Color.hooprBrandAccent, lineWidth: 2)
        case .open:
            EmptyView()
        }
    }
}

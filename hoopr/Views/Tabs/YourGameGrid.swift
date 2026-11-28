import SwiftUI

/// Home's "Your game": four numbers, all on screen at once — runs, courts,
/// hosted, your squad's record (the Home redesign, 2026-11-11; decision 1, a
/// static grid instead of the rotating scoreboard).
///
/// **On the scoreboard's screen** (`ScoreboardHousing`), so it keeps the look
/// the board had — LED-orange labels with their icons over the numbers — but
/// with no rotation, no timer and no pause control: four numbers fit, so there
/// is nothing to take turns.
///
/// **Two columns, one from `.xxLarge`.** There a two-digit record such as
/// "12–10" at the numeral tier (about 52pt) is wider than half the screen,
/// and no text in the app shrinks to fit, so the cells stack instead.
///
/// **Two tiers of number**, as the board had them: the squad's record is a
/// query over results two leaders confirmed, so it takes the `numeral` tier;
/// the run counts are self-reported and stop a step below at `display`.
struct YourGameGrid: View {
    let stats: [HomeViewModel.GameStat]

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ScoreboardHousing {
            LazyVGrid(columns: columns, alignment: .leading, spacing: Spacing.xl) {
                ForEach(stats) { stat in
                    cell(stat)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((["Your game"] + stats.map(\.spoken)).joined(separator: ". "))
    }

    private var columns: [GridItem] {
        let count = dynamicTypeSize >= .xxLarge ? 1 : 2
        return Array(repeating: GridItem(.flexible(), spacing: Spacing.md, alignment: .topLeading), count: count)
    }

    private func cell(_ stat: HomeViewModel.GameStat) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.xs) {
                if let standing = stat.standing {
                    SquadCrest(squad: standing.squad, size: SquadCrest.Size.inline)
                } else {
                    Image(systemName: Self.symbol(for: stat.kind))
                }
                Text(stat.label)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .hooprType(.label)
            .foregroundStyle(Color.hooprScoreboardLabel)
            // As tall as the crest, so the four label rows sit level whether
            // a cell wears a symbol or the squad's crest.
            .frame(minHeight: SquadCrest.Size.inline)

            valueText(stat)
                .hooprType(Self.role(for: stat.kind))
                .monospacedDigit()
                .foregroundStyle(Color.hooprScoreboardText)
                .hooprNumericTransition(text: stat.value)
                .lineLimit(1)

            Text(stat.detail)
                .hooprType(.caption)
                .foregroundStyle(Color.hooprScoreboardDim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A record's dash is set as a separator, as on the band and the board;
    /// everything else is its value as written.
    private func valueText(_ stat: HomeViewModel.GameStat) -> Text {
        if let record = stat.standing?.record {
            return SquadRecordLine.recordText(record, dynamicTypeSize: dynamicTypeSize, dashColor: .hooprScoreboardDim)
        }
        return Text(stat.value)
    }

    /// The confirmed record takes the numeral; self-reported counts stop a
    /// step below it.
    static func role(for kind: HomeViewModel.GameStat.Kind) -> HooprTextRole {
        kind == .squad ? .numeral : .display
    }

    /// Each cell's icon. The squad shows its crest instead, once its record
    /// has loaded.
    static func symbol(for kind: HomeViewModel.GameStat.Kind) -> String {
        switch kind {
        case .runs: return "basketball.fill"
        case .courts: return "sportscourt.fill"
        case .hosted: return "crown.fill"
        case .squad: return "shield.fill"
        }
    }
}

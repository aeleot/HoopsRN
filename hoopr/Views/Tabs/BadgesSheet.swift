import SwiftUI

/// Every badge, earned or not, with where you stand on each — what Home's
/// "All badges ›" opens (the Home redesign, 2026-11-11).
///
/// One list in catalog order (`Badge.all`), under a line saying how many are
/// earned. An earned row is lit — the symbol in the accent, a check at the
/// end; one still to go shows "4 of 10 courts" and a track. Read-only:
/// badges are derived, so there is nothing here to tap but Done.
struct BadgesSheet: View {
    let progress: [BadgeProgress]
    let onDismiss: () -> Void

    private var earnedCount: Int { BadgeProgress.earned(in: progress).count }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    summary

                    DividedRows(leadingInset: 0) {
                        ForEach(progress) { item in
                            row(item)
                        }
                    }
                }
                .padding(.horizontal, Spacing.pageMargin)
                .padding(.top, Spacing.md)
                .padding(.bottom, Spacing.xxxl)
            }
            .background(Color.hooprBackground)
            .navigationTitle("Badges")
            #if os(iOS) || os(visionOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: onDismiss)
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.hooprBrandAccent)
                }
            }
        }
    }

    private var summary: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
            Text("\(earnedCount) of \(progress.count)")
                .hooprType(.display)
                .monospacedDigit()
                .foregroundStyle(Color.hooprPrimaryText)
            Text("earned")
                .hooprType(.subhead)
                .foregroundStyle(Color.hooprSecondaryText)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(earnedCount) of \(progress.count) badges earned")
        .accessibilityAddTraits(.isHeader)
    }

    private func row(_ item: BadgeProgress) -> some View {
        HStack(alignment: .center, spacing: Spacing.md) {
            Image(systemName: item.badge.symbol)
                .hooprFont(22, weight: .semibold, maximumSize: 30)
                .foregroundStyle(item.isEarned ? Color.hooprBrandAccent : Color.hooprSecondaryText)
                .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(item.badge.name)
                    .hooprType(.subhead)
                    .foregroundStyle(Color.hooprPrimaryText)
                    .fixedSize(horizontal: false, vertical: true)

                Text(item.badge.goal)
                    .hooprType(.caption)
                    .foregroundStyle(Color.hooprSecondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                if !item.isEarned {
                    HStack(spacing: Spacing.sm) {
                        GeometryReader { proxy in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.hooprFill)
                                Capsule()
                                    .fill(Color.hooprBrandAccent)
                                    .frame(width: item.fraction == 0 ? 0 : max(6, proxy.size.width * item.fraction))
                            }
                        }
                        .frame(height: 6)

                        Text(item.countText)
                            .hooprType(.caption)
                            .monospacedDigit()
                            .foregroundStyle(Color.hooprSecondaryText)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .padding(.top, Spacing.hairline)
                }
            }

            Spacer(minLength: Spacing.sm)

            if item.isEarned {
                Image(systemName: "checkmark.circle.fill")
                    .hooprType(.headline)
                    .foregroundStyle(Color.hooprBrandAccent)
            }
        }
        .padding(.vertical, Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            item.isEarned
                ? "\(item.badge.name), earned. \(item.badge.goal)"
                : "\(item.badge.name), \(item.countText). \(item.badge.goal)"
        )
    }
}

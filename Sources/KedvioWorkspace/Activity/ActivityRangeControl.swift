import SwiftUI

struct ActivityRangeControl: View {
    @Environment(\.colorScheme) private var scheme
    @Namespace private var rangeHighlight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focusedRange: Int?
    @Binding var selection: Int

    var body: some View {
        HStack(spacing: 2) {
            ForEach([7, 30], id: \.self) { days in
                Button {
                    selection = days
                } label: {
                    Text("\(days) days")
                        .font(KedvioFont.segmentLabel)
                        .foregroundStyle(selection == days ? KedvioTheme.ink : KedvioTheme.controlLabel)
                        .frame(width: 64, height: 24)
                        .background {
                            if selection == days {
                                RoundedRectangle(cornerRadius: KedvioTheme.Radius.chip, style: .continuous)
                                    .fill(KedvioTheme.segment)
                                    .shadow(color: .black.opacity(scheme == .dark ? 0.35 : 0.14), radius: 1.5, y: 1)
                                    .matchedGeometryEffect(id: "range", in: rangeHighlight)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focused($focusedRange, equals: days)
                .accessibilityAddTraits(selection == days ? .isSelected : [])
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: selection)
        .padding(2)
        .background(KedvioTheme.segmentTrack, in: RoundedRectangle(cornerRadius: KedvioTheme.Radius.control, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: KedvioTheme.Radius.control, style: .continuous).strokeBorder(ControlEdge()) }
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Activity date range")
        .onMoveCommand { direction in
            switch direction {
            case .left: selection = 7
            case .right: selection = 30
            default: return
            }
            focusedRange = selection
        }
    }
}

/// The first row of every page that follows the 7/30-day range (the Activity pages and Tools): what
/// the page shows and its dates on the left, refresh and the range on the right.
/// The controls sit in the row rather than over it, so the row is as tall as they are and the gap
/// below it matches the gap between cards.
struct RangeRow<Leading: View, Refresh: View>: View {
    /// Ends in a comma, which leads into the dates.
    let blurb: String
    let report: ActivityReport?
    @Binding var range: Int
    @ViewBuilder var leading: Leading
    @ViewBuilder var refresh: Refresh

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                leading
                if let first = report?.days.first, let last = report?.days.last {
                    let dateStyle = Date.FormatStyle.dateTime.month(.abbreviated).day()
                    Text(blurb + " ")
                        + Text(first.date.formatted(dateStyle) + " – " + last.date.formatted(dateStyle))
                        .foregroundColor(KedvioTheme.ink).fontWeight(.medium)
                } else {
                    // With no report yet it ends at the sentence.
                    Text(String(blurb.dropLast(blurb.hasSuffix(",") ? 1 : 0)))
                }
            }
            .font(KedvioFont.body)
            .foregroundStyle(KedvioTheme.inkSecondary)
            .lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
            HStack(spacing: 10) {
                refresh
                ActivityRangeControl(selection: $range)
            }
            .fixedSize()
        }
    }
}

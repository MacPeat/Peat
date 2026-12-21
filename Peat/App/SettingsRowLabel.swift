import SwiftUI

/// Navigation buttons and the renderer menu share the same trailing columns.
/// The compact rows in Game Settings use its existing text-only labels.
struct SettingsRowLabel: View {
    let title: String
    let symbol: String
    var detail: String?
    var value: String?
    var note: String?
    var compact = false
    var valueColor: Color = .secondary
    var showsChevron = true

    var body: some View {
        HStack(spacing: 10) {
            if compact {
                Text(title).font(.caption).foregroundStyle(.secondary)
            } else {
                Image(systemName: symbol)
                    .frame(width: 20).foregroundStyle(PeatTheme.accent).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).fontWeight(.medium)
                    if let detail { Text(detail).font(.callout).foregroundStyle(.secondary) }
                }
            }
            Spacer(minLength: 0)
            if let value {
                VStack(alignment: .trailing, spacing: 3) {
                    Text(verbatim: value).foregroundStyle(valueColor)
                    if let note { Text(verbatim: note).font(.caption).foregroundStyle(.secondary) }
                }
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
            }
            Image(systemName: "chevron.forward")
                .foregroundStyle(.secondary)
                .frame(width: 10)
                .opacity(showsChevron ? 1 : 0)
                .accessibilityHidden(true)
        }
        .padding(.vertical, compact ? 6 : 9)
        .frame(maxWidth: .infinity, minHeight: compact ? 34 : (detail == nil ? 52 : 60))
        .contentShape(Rectangle())
    }
}

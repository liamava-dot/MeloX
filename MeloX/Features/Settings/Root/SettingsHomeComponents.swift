import SwiftUI

struct SettingsHomeSectionCard: View {
    let items: [SettingsCatalogItem]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(items) { item in
                if item.id != items.first?.id {
                    Divider().padding(.leading, 58)
                }
                row(for: item)
            }
        }
        .background(
            Color(uiColor: .secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 26)
        )
    }

    private func row(
        for item: SettingsCatalogItem
    ) -> some View {
        NavigationLink(value: item.route) {
            HStack(spacing: 14) {
                Image(systemName: item.systemImage)
                    .font(.title3.weight(.medium))
                    .foregroundStyle(.tint)
                    .frame(width: 30)
                    .accessibilityHidden(true)

                Text(item.title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)

                Spacer(minLength: 8)

                Image(systemName: "chevron.forward")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

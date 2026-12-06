import SwiftUI

struct SettingsSectionHeader: View {
    static let fontSize: CGFloat = 11.5
    static let fontWeight = Font.Weight.semibold

    let title: String

    var body: some View {
        Text(title)
            .font(Self.labelFont)
            .tracking(0.15)
            .appSecondaryLabelStyle()
            .textCase(nil)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }

    static var labelFont: Font {
        AppTheme.headingFont(size: fontSize, weight: fontWeight)
    }
}

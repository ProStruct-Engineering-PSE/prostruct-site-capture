import SwiftUI

/// The ProStruct theme, matched to the PM Hub (pse-pm-hub): emerald-700 for buttons and links, the logo's dark teal
/// for brand text, the hub's green header gradient, emerald-50 panels. Colours live in Assets.xcassets with dark-mode
/// variants. Status colours are a shade darker than the usual system ones so they stay readable in sunlight.
enum Brand {
    /// Buttons, links, selection (also the app-wide accent: ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME).
    static let accent = Color("AccentColor")
    /// The logo colour, for brand text and headers.
    static let teal = Color("BrandTeal")
    /// Light green panels (hub: emerald-50).
    static let tintPanel = Color("BrandTint")
    static let warning = Color("StatusWarning")
    static let error = Color("StatusError")
    static let success = Color("StatusSuccess")
    /// The hub's header gradient (#134e35 → #1a6b47).
    static let headerGradient = LinearGradient(colors: [Color("BrandHeaderTop"), Color("BrandHeaderBottom")],
                                               startPoint: .topLeading, endPoint: .bottomTrailing)
    /// Corner radius of cards and panels (hub: 0.625rem).
    static let cornerRadius: CGFloat = 10
    /// Minimum height of a tap target in the field (gloves, sun): Apple's 44 pt plus a margin.
    static let fieldTapHeight: CGFloat = 50
}

/// "ProStruct Engineering" wordmark (white in dark mode).
struct BrandWordmark: View {
    var height: CGFloat = 40
    var body: some View {
        Image("Wordmark")
            .resizable()
            .scaledToFit()
            .frame(height: height)
            .accessibilityLabel("ProStruct Engineering")
    }
}

/// Green header band like the hub's modal headers: a title and an optional line under it.
struct BrandHeader: View {
    let title: String
    var subtitle: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.title3.weight(.semibold))
            if let subtitle { Text(subtitle).font(.callout).opacity(0.9) }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Brand.headerGradient, in: RoundedRectangle(cornerRadius: Brand.cornerRadius))
    }
}

/// The main action of a screen: full width, tall enough for gloves, brand green.
struct BrandPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: Brand.fieldTapHeight)
            // Disabled: grey with grey text, readable in light and dark mode (a faded green with white text was
            // hard to read in dark mode, round 3 review).
            .foregroundStyle(isEnabled ? Color.white : Color(.secondaryLabel))
            .background(isEnabled ? Brand.accent.opacity(configuration.isPressed ? 0.8 : 1) : Color(.systemGray5),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// The same size, quieter: possible, but not the thing to do first.
struct BrandSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .lineLimit(1).minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: Brand.fieldTapHeight)
            .foregroundStyle(Brand.accent)
            .background(Brand.accent.opacity(configuration.isPressed ? 0.2 : 0.12),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

extension ButtonStyle where Self == BrandSecondaryButtonStyle {
    static var brandSecondary: BrandSecondaryButtonStyle { BrandSecondaryButtonStyle() }
}

extension ButtonStyle where Self == BrandPrimaryButtonStyle {
    static var brandPrimary: BrandPrimaryButtonStyle { BrandPrimaryButtonStyle() }
}

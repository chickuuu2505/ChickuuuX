import CoreText
import SwiftUI

/// Google Sans Flex, bundled with the app.
enum AppFont {
    enum Weight: String {
        case regular = "GoogleSansFlex24pt-Regular"
        case medium = "GoogleSansFlex24pt-Medium"
        case semibold = "GoogleSansFlex24pt-SemiBold"
    }

    static func font(_ size: CGFloat, _ weight: Weight = .regular) -> Font {
        .custom(weight.rawValue, size: size, relativeTo: .body)
    }

    /// Call once at launch, before any text is drawn.
    static func register() {
        for name in ["Regular", "Medium", "SemiBold"] {
            guard let url = Bundle.main.url(
                forResource: "GoogleSansFlex_24pt-\(name)",
                withExtension: "ttf"
            ) else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
}

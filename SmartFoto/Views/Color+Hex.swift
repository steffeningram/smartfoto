import SwiftUI

extension Color {
    /// Creates a SwiftUI `Color` from a CSS-style hex string (e.g. `"#FF5733"`),
    /// via the shared `HexColor` parser so it matches the PDF exporter exactly.
    /// Invalid strings fall back to black.
    init(hex: String) {
        let c = HexColor.rgb(from: hex) ?? (r: 0, g: 0, b: 0)
        self.init(red: c.r, green: c.g, blue: c.b)
    }
}

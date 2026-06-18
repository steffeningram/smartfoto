import Foundation

/// Describes the background fill of a page.
enum BackgroundFill {
    /// White / no fill (the default).
    case none
    /// Solid color expressed as a CSS-style hex string, e.g. `"#FF0000"`.
    case color(hex: String)

    /// Convenience for an explicit white background.
    static let white = BackgroundFill.color(hex: "#FFFFFF")
}

// MARK: - Hex parsing

/// Shared parser for CSS-style hex colour strings, used by both the SwiftUI canvas
/// (`Color`) and the Core Graphics PDF exporter (`CGColor`) so the two can't drift.
enum HexColor {
    /// Parses `"#RRGGBB"` or `"RRGGBB"` into RGB components in 0...1, or `nil` if
    /// the string isn't a valid 6-digit hex colour.
    static func rgb(from hex: String) -> (r: Double, g: Double, b: Double)? {
        let cleaned = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard cleaned.count == 6 else { return nil }
        var value: UInt64 = 0
        guard Scanner(string: cleaned).scanHexInt64(&value) else { return nil }
        return (
            r: Double((value & 0xFF0000) >> 16) / 255.0,
            g: Double((value & 0x00FF00) >> 8)  / 255.0,
            b: Double( value & 0x0000FF)        / 255.0
        )
    }
}

// MARK: - Codable

extension BackgroundFill: Codable {
    private enum CodingKeys: String, CodingKey {
        case type
        case hex
    }

    private enum FillType: String, Codable {
        case none
        case color
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type_ = try container.decode(FillType.self, forKey: .type)
        switch type_ {
        case .none:
            self = .none
        case .color:
            let hex = try container.decode(String.self, forKey: .hex)
            self = .color(hex: hex)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .none:
            try container.encode(FillType.none, forKey: .type)
        case .color(let hex):
            try container.encode(FillType.color, forKey: .type)
            try container.encode(hex, forKey: .hex)
        }
    }
}

// MARK: - Equatable

extension BackgroundFill: Equatable {
    static func == (lhs: BackgroundFill, rhs: BackgroundFill) -> Bool {
        switch (lhs, rhs) {
        case (.none, .none):
            return true
        case (.color(let a), .color(let b)):
            return a == b
        default:
            return false
        }
    }
}

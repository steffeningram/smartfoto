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

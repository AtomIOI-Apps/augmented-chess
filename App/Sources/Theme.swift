import SwiftUI
import ChessCore

/// Colours from design/tokens.json (shell subset).
enum Theme {
    static let bg = Color(hex: 0x111111)
    static let raised = Color(hex: 0x1A1A1A)
    static let elevated = Color(hex: 0x232323)
    static let textPrimary = Color(hex: 0xF2F2F2)
    static let textSecondary = Color(hex: 0xA6A6A6)
    static let ember = Color(hex: 0xE8692C)
    static let danger = Color(hex: 0xE5484D)
    static let boardLight = Color(hex: 0xE9D8B4)   // sand theme
    static let boardDark = Color(hex: 0xA97E55)
    static let lastMove = Color(hex: 0xF6D23E)
    static let moveAugment = Color(hex: 0x2EC4B6)

    static func tier(_ t: AugmentTier) -> Color {
        switch t {
        case .silver: Color(hex: 0xB8C0CC)
        case .gold: Color(hex: 0xE3B341)
        case .prismatic: Color(hex: 0xC77DFF)
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255)
    }
}

extension PieceKind {
    /// Filled chess glyphs with U+FE0E so iOS draws text, not the pawn emoji.
    var glyph: String {
        switch self {
        case .king: "\u{265A}\u{FE0E}"
        case .queen: "\u{265B}\u{FE0E}"
        case .rook: "\u{265C}\u{FE0E}"
        case .bishop: "\u{265D}\u{FE0E}"
        case .knight: "\u{265E}\u{FE0E}"
        case .pawn: "\u{265F}\u{FE0E}"
        }
    }
}

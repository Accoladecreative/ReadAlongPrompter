import SwiftUI
import UIKit

/// Colour of the word you're on.
enum HighlightColor: String, CaseIterable, Identifiable {
    case yellow, green, cyan, pink, orange

    var id: String { rawValue }
    var label: String { rawValue.capitalized }

    var uiColor: UIColor {
        switch self {
        case .yellow: return .systemYellow
        case .green: return .systemGreen
        case .cyan: return .systemCyan
        case .pink: return .systemPink
        case .orange: return .systemOrange
        }
    }

    var color: Color { Color(uiColor: uiColor) }
}

/// Font of the prompter text.
enum PrompterFont: String, CaseIterable, Identifiable {
    case standard, rounded, serif, mono

    var id: String { rawValue }

    var label: String {
        switch self {
        case .standard: return "Standard"
        case .rounded: return "Rounded"
        case .serif: return "Serif"
        case .mono: return "Monospaced"
        }
    }

    func uiFont(size: CGFloat) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: .bold)
        let design: UIFontDescriptor.SystemDesign
        switch self {
        case .standard: return base
        case .rounded: design = .rounded
        case .serif: design = .serif
        case .mono: design = .monospaced
        }
        guard let descriptor = base.fontDescriptor.withDesign(design) else { return base }
        return UIFont(descriptor: descriptor, size: size)
    }
}

import Foundation

enum Shortcut: Equatable {
    case tool(Tool), eyedropper, autoBalance, spots, brush

    init?(_ code: UInt16, shift: Bool) {
        let digits: [UInt16] = [18, 19, 20, 21, 23, 22, 26]
        switch (code, shift) {
        case (13, false): self = .eyedropper
        case (13, true): self = .autoBalance
        case (1, false): self = .spots
        case (11, false): self = .brush
        case (_, false):
            guard let i = digits.firstIndex(of: code), i < Tool.allCases.count else { return nil }
            self = .tool(Tool.allCases[i])
        default: return nil
        }
    }
}

extension AppModel {
    func open(_ shortcut: Shortcut) {
        switch shortcut {
        case let .tool(t):
            if tool != t { tool = t } else if t == .preset { arrowsOnPhotos = false }
        case .eyedropper:
            if tool != .light { tool = .light }
            startPicking()
        case .autoBalance:
            if tool != .light { tool = .light }
            autoBalance()
        case .spots:
            if tool != .effects { tool = .effects }
            toggleSpotting()
        case .brush:
            if tool != .light { tool = .light }
            toggleBrushing()
        }
    }
}

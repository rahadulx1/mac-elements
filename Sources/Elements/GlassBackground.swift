import AppKit
import SwiftUI

extension View {
    /// The menu bar panel's background and shape. Liquid Glass (regular, clear or tinted) on macOS 26 and
    /// later; the frosted panel material otherwise, or when chosen.
    @ViewBuilder func panelGlass(_ style: PanelGlass, tint: Color?, cornerRadius: CGFloat = 16) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26.0, *), style != .frosted {
            switch style {
            case .clear:
                self.glassEffect(.clear, in: shape)
            case .tinted:
                self.glassEffect(.regular.tint((tint ?? .accentColor).opacity(0.3)), in: shape)
            default:
                self.glassEffect(.regular, in: shape)
            }
        } else {
            self
                .background(FrostedBackground())
                .clipShape(shape)
                .overlay(shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
        }
    }
}

/// The system's menu/popover material behind the panel content.
private struct FrostedBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .popover
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

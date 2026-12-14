import AppKit
import SwiftUI
import G102Kit

/// Swatches for picking a color inside the menu bar window, plus a bridge to the system color panel.
enum Palette {
    static let colors: [RGB] = [
        "FF0000", "FF4000", "FF8000", "FFC000", "FFFF00", "80FF00", "00FF00", "00FF80",
        "00FFFF", "00A0FF", "0040FF", "0000FF", "8000FF", "C000FF", "FF00FF", "FF0080",
        "FFFFFF", "FFB070", "FF8080", "80FF80", "80C0FF", "C080FF", "FFD0E0", "404040",
    ].map { hex in
        let v = UInt32(hex, radix: 16)!
        return RGB(r: UInt8(v >> 16 & 0xFF), g: UInt8(v >> 8 & 0xFF), b: UInt8(v & 0xFF))
    }
}

extension RGB {
    var swiftUIColor: Color { Color(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255) }
    var nsColor: NSColor { NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1) }
}

/// Opens the shared NSColorPanel in front of everything and reports changes continuously.
final class ColorPanelBridge: NSObject {
    private var onChange: ((RGB) -> Void)?

    func open(with color: RGB, onChange: @escaping (RGB) -> Void) {
        self.onChange = onChange
        let panel = NSColorPanel.shared
        panel.showsAlpha = false
        panel.isContinuous = true
        panel.setTarget(nil)
        panel.color = color.nsColor
        panel.setTarget(self)
        panel.setAction(#selector(changed(_:)))
        panel.level = .floating
        NSApp.activate(ignoringOtherApps: true)
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    @objc private func changed(_ sender: NSColorPanel) {
        guard let c = sender.color.usingColorSpace(.sRGB) else { return }
        onChange?(RGB(unitRed: c.redComponent, green: c.greenComponent, blue: c.blueComponent))
    }
}

struct SwatchButton: View {
    let color: RGB
    let selected: Bool
    var size: CGFloat = 22
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            RoundedRectangle(cornerRadius: 5)
                .fill(color.swiftUIColor)
                .frame(width: size, height: size)
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.primary.opacity(0.25), lineWidth: 1))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.accentColor, lineWidth: selected ? 2 : 0).padding(-3))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct PaletteGrid: View {
    let current: RGB
    let pick: (RGB) -> Void
    let more: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 8), count: 8), spacing: 8) {
                ForEach(Palette.colors, id: \.self) { c in
                    SwatchButton(color: c, selected: c == current, action: { pick(c) })
                }
            }
            Button("More colors…", action: more).buttonStyle(.link).font(.caption)
        }
    }
}

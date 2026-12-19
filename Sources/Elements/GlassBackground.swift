import AppKit
import SwiftUI

extension View {
    /// The menu bar panel's background: Liquid Glass on macOS 26 and later (the window's own blur is made
    /// transparent so the glass shows through); the system's standard panel material before that.
    @ViewBuilder func panelGlass(cornerRadius: CGFloat = 16) -> some View {
        if #available(macOS 26.0, *) {
            self
                .glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
                .background(ClearWindowBackground())
        } else {
            self
        }
    }
}

/// Makes the hosting window transparent: clear background, and the window's own blur backdrop hidden.
/// Dumps the view hierarchy when `ELEMENTS_DUMP_PANEL` names a file (debugging aid).
private struct ClearWindowBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                window.isOpaque = false
                window.backgroundColor = .clear
                guard let root = window.contentView?.superview ?? window.contentView else { return }
                Self.clear(root, keeping: self)
                window.invalidateShadow()
                if let path = ProcessInfo.processInfo.environment["ELEMENTS_DUMP_PANEL"] {
                    var out = "window \(type(of: window)) frame \(window.frame)\n"
                    Self.dump(root, depth: 0, into: &out)
                    try? out.write(toFile: path, atomically: true, encoding: .utf8)
                }
            }
        }

        /// Hides visual-effect views that sit beside the content (the window's own blur backdrop). One that
        /// contains the content is left alone, so the panel can never end up blank.
        static func clear(_ view: NSView, keeping probe: NSView) {
            if let fx = view as? NSVisualEffectView, !probe.isDescendant(of: fx) {
                fx.isHidden = true
                return
            }
            for sub in view.subviews { clear(sub, keeping: probe) }
        }

        static func dump(_ v: NSView, depth: Int, into out: inout String) {
            let fx = (v as? NSVisualEffectView).map { " fx material=\($0.material.rawValue) state=\($0.state.rawValue) hidden=\($0.isHidden)" } ?? ""
            out += String(repeating: "  ", count: depth) + "\(type(of: v)) \(v.frame)\(fx)\n"
            for s in v.subviews { dump(s, depth: depth + 1, into: &out) }
        }
    }
}

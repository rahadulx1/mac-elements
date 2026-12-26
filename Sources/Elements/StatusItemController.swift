import AppKit
import Combine
import SwiftUI
import SystemStatsKit

/// The menu bar item and its panel, in AppKit. The item's image is drawn directly (no SwiftUI layout pass)
/// and only when the text it shows changes; the panel's SwiftUI content exists only while it is open.
@MainActor
final class StatusItemController: NSObject, NSWindowDelegate {
    static let shared = StatusItemController()

    private var item: NSStatusItem?
    private let content = StatusContentView()
    private var panel: MenuPanelWindow?
    private var outsideClickMonitor: Any?
    private var anchorTop: NSPoint?
    private var lastClosed = Date.distantPast
    private var subscriptions: Set<AnyCancellable> = []

    func install() {
        guard item == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        if let button = item.button {
            content.frame = button.bounds
            content.autoresizingMask = [.width, .height]
            button.addSubview(content)
            button.setAccessibilityLabel("Elements")
        }
        self.item = item

        StatsController.shared.$labelItems
            .combineLatest(BluetoothController.shared.$menuBarItems, KeyEngine.shared.$enabled)
            .combineLatest(ClaudeUsageController.shared.$menuBarItems, Caffeine.shared.$isOn)
            .map { base, claude, caffeine in
                let cup = caffeine ? [StatsController.LabelItem(metric: nil, symbol: "cup.and.saucer.fill", text: "")] : []
                return (cup + claude + base.1 + base.0, base.2)
            }
            .removeDuplicates { $0 == $1 }
            .sink { [weak self] items, enabled in self?.updateImage(items: items, keyboardOn: enabled) }
            .store(in: &subscriptions)
    }

    /// Repaints the item. Its length changes only when the content outgrows it or shrinks by a whole step,
    /// because every length change makes the menu bar re-layout.
    private func updateImage(items: [StatsController.LabelItem], keyboardOn: Bool) {
        guard let item else { return }
        let image: NSImage?
        if items.isEmpty {
            image = NSImage(systemSymbolName: keyboardOn ? "keyboard.fill" : "keyboard", accessibilityDescription: "Elements")
        } else {
            image = StatusImage.make(items)
        }
        content.image = image
        let padding: CGFloat = 8
        let needed = ceil((image?.size.width ?? 16) + padding)
        let step: CGFloat = 6
        if item.length < needed || item.length - needed >= step {
            item.length = ceil(needed / step) * step
        }
    }

    // MARK: - Panel

    @objc func togglePanel() {
        if panel != nil { closePanel(); return }
        // The click that took focus away (and so closed the panel) must not reopen it.
        guard Date().timeIntervalSince(lastClosed) > 0.25 else { return }
        openPanel()
    }

    func openPanel() {
        guard panel == nil, let button = item?.button, let buttonWindow = button.window else { return }
        let window = MenuPanelWindow()
        window.delegate = self
        let host = NSHostingView(rootView: MenuPanel())
        window.contentView = host
        window.setContentSize(host.fittingSize)

        let buttonRect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let screen = buttonWindow.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? buttonRect
        var x = buttonRect.minX
        x = min(x, visible.maxX - window.frame.width - 6)
        x = max(x, visible.minX + 6)
        let top = NSPoint(x: x, y: buttonRect.minY - 4)
        anchorTop = top
        window.setFrameTopLeftPoint(top)

        window.alphaValue = 0
        window.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            window.animator().alphaValue = 1
        }
        button.highlight(true)
        panel = window

        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.closePanel() }
        }
    }

    func closePanel() {
        guard let window = panel else { return }
        panel = nil
        lastClosed = Date()
        if let m = outsideClickMonitor { NSEvent.removeMonitor(m) }
        outsideClickMonitor = nil
        item?.button?.highlight(false)
        window.orderOut(nil)
        window.contentView = nil // tears the SwiftUI content down: watchers stop, memory is freed
    }

    func windowDidResignKey(_ notification: Notification) { closePanel() }

    /// Sections fold in and out: keep the top edge under the menu bar while the height changes.
    func windowDidResize(_ notification: Notification) {
        guard let window = panel, let top = anchorTop else { return }
        if abs(window.frame.maxY - top.y) > 0.5 || abs(window.frame.minX - top.x) > 0.5 {
            window.setFrameTopLeftPoint(top)
        }
        window.invalidateShadow()
    }
}

/// Draws the item's image tinted for the menu bar (template style). Setting `image` only repaints: unlike
/// `NSStatusBarButton.image`, it never triggers a layout pass.
final class StatusContentView: NSView {
    var image: NSImage? {
        didSet { needsDisplay = true }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil } // clicks go to the button

    override func draw(_ dirtyRect: NSRect) {
        guard let image, let ctx = NSGraphicsContext.current else { return }
        let size = image.size
        let rect = NSRect(x: floor((bounds.width - size.width) / 2), y: floor((bounds.height - size.height) / 2),
                          width: size.width, height: size.height)
        ctx.saveGraphicsState()
        image.draw(in: rect)
        // Template tint: the label colour of the menu bar's current appearance, through the image's alpha.
        NSColor.labelColor.set()
        rect.fill(using: .sourceAtop)
        ctx.restoreGraphicsState()
    }
}

/// Borderless, transparent panel that can take key focus without activating the app (like system menu
/// bar panels). The SwiftUI content draws the glass and the rounded shape.
final class MenuPanelWindow: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 310, height: 300),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        isReleasedWhenClosed = false
        isMovable = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        (delegate as? StatusItemController)?.closePanel()
    }
}

/// Draws the menu bar stats as one template image with AppKit text drawing.
@MainActor
enum StatusImage {
    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)
    private static let small = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium)
    private static let symbolConfig = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
    private static var symbols: [String: NSImage] = [:]

    /// Every value gets a fixed-width slot sized for its widest usual reading, so a changing number never
    /// shifts the items next to it. A rare wider value (a 3-digit temperature) still fits: the slot grows.
    private static var slotWidths: [String: CGFloat] = [:]

    private static func slot(_ key: String, _ samples: [String], _ font: NSFont) -> CGFloat {
        if let w = slotWidths[key] { return w }
        let w = ceil(samples.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0)
        slotWidths[key] = w
        return w
    }

    /// Widest usual menu bar value for each item (digits are monospaced, so "8" stands for any digit).
    private static func widest(_ m: Metric?) -> [String] {
        switch m {
        case .cpu?: return ["100%"]
        case .memory?: return [ProcessInfo.processInfo.physicalMemory >= 100 << 30 ? "888.8G" : "88.8G"]
        case .temperature?: return ["88°"]
        case .power?: return ["8.8W", "88W"]
        case .storage?: return ["888G", "8.8G"]
        case .network?, nil: return ["100%"]
        }
    }

    /// Number part of a speed ("8.0K", "999B"); the arrow is drawn separately so it never moves.
    private static let rateSamples = ["B", "K", "M", "G"].flatMap { ["888" + $0, "8.8" + $0] }

    private static func symbol(_ name: String) -> NSImage? {
        if let s = symbols[name] { return s }
        let s = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(symbolConfig)
        symbols[name] = s
        return s
    }

    static func make(_ items: [StatsController.LabelItem]) -> NSImage {
        let height = NSStatusBar.system.thickness
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        let smallAttrs: [NSAttributedString.Key: Any] = [.font: small, .foregroundColor: NSColor.black]
        let gap: CGFloat = 8

        // Measure each item: (width, draw at x).
        var parts: [(width: CGFloat, draw: (CGFloat) -> Void)] = []
        for item in items {
            if let down = item.text2 {
                let arrowW = slot("arrow", ["↑", "↓"], small)
                let numberW = slot("rate", rateSamples, small)
                let lineHeight = ceil(small.ascender - small.descender)
                let block = lineHeight * 2 - 2
                let y0 = floor((height - block) / 2)
                let lines = [(item.text, y0 + lineHeight - 2), (down, y0)]
                let numbersW = max(numberW, lines.map { (String($0.0.dropFirst()) as NSString).size(withAttributes: smallAttrs).width }.max() ?? 0)
                parts.append((arrowW + numbersW, { x in
                    for (text, y) in lines {
                        (String(text.prefix(1)) as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: smallAttrs)
                        let n = String(text.dropFirst()) as NSString
                        let w = n.size(withAttributes: smallAttrs).width
                        n.draw(at: NSPoint(x: x + arrowW + numbersW - w, y: y), withAttributes: smallAttrs)
                    }
                }))
            } else {
                let text = item.text as NSString
                let textSize = text.size(withAttributes: attrs)
                let sym = symbol(item.symbol)
                let symSize = sym?.size ?? .zero
                let symGap: CGFloat = sym == nil || item.text.isEmpty ? 0 : 2
                let textW = item.text.isEmpty ? 0 : max(textSize.width, slot("v." + (item.metric?.rawValue ?? "other"), widest(item.metric), font))
                parts.append((ceil(symSize.width + symGap + textW), { x in
                    sym?.draw(in: NSRect(x: x, y: floor((height - symSize.height) / 2),
                                         width: symSize.width, height: symSize.height))
                    text.draw(at: NSPoint(x: x + symSize.width + symGap, y: floor((height - textSize.height) / 2)),
                              withAttributes: attrs)
                }))
            }
        }
        let width = parts.map(\.width).reduce(0, +) + gap * CGFloat(max(parts.count - 1, 0))
        let image = NSImage(size: NSSize(width: max(width, 1), height: height), flipped: false) { _ in
            var x: CGFloat = 0
            for p in parts {
                p.draw(x)
                x += p.width + gap
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

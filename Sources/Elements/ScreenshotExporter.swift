import AppKit
import SwiftUI
import SystemStatsKit

/// Developer tool: `Elements --screenshots <dir>` renders the real windows to PNG files (used for the README)
/// and quits. It works from inside the app, so it needs no Screen Recording permission.
@MainActor
enum ScreenshotExporter {
    /// True during a screenshot run, so setup banners (permissions) are left out of the README images.
    static var isRunning = false

    static func run(into path: String) {
        isRunning = true
        let dir = URL(fileURLWithPath: path, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000) // let the engine and mouse controller settle
            for page in Page.allCases {
                await capture(MainWindow(initialPage: page), size: NSSize(width: 820, height: 540),
                              titled: true, to: dir.appendingPathComponent("\(page.rawValue).png"))
            }
            StatsController.shared.setPanelVisible(true)
            try? await Task.sleep(nanoseconds: 3_000_000_000) // two stats samples, so CPU shows a value
            let panel = MenuPanel().padding(10).background(Color(nsColor: .windowBackgroundColor))
            await capture(panel, size: NSHostingView(rootView: panel).fittingSize,
                          titled: false, to: dir.appendingPathComponent("menu-panel.png"))
            menuBarStrip(to: dir.appendingPathComponent("menu-bar.png"))
            NSApp.terminate(nil)
        }
    }

    private static func capture<V: View>(_ view: V, size: NSSize, titled: Bool, to url: URL) async {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: titled ? [.titled, .closable, .resizable] : [.borderless],
                              backing: .buffered, defer: false)
        window.title = "Elements"
        window.contentView = NSHostingView(rootView: view)
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        try? await Task.sleep(nanoseconds: 800_000_000)
        if let target = titled ? window.contentView?.superview : window.contentView { write(target, to: url) }
        window.orderOut(nil)
    }

    private static func write(_ view: NSView, to url: URL) {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    /// The menu bar item as it looks on a light menu bar, with sample values (the real drawing code).
    private static func menuBarStrip(to url: URL) {
        var s = SystemSnapshot()
        s.cpuPercent = 12; s.memoryUsedBytes = 5_500_000_000; s.temperatureC = 52; s.powerWatts = 20
        let items = Metric.allCases.filter { $0 != .network }
            .map { StatsController.LabelItem(metric: $0, text: StatsFormat.menuBarValue($0, s)) }
        let label = StatusImage.make(items)
        let pad = NSSize(width: 20, height: 7)
        let scale: CGFloat = 3
        let size = NSSize(width: label.size.width + pad.width * 2, height: label.size.height + pad.height * 2)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale),
                                         pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(white: 0.93, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: 8, y: 0, width: size.width - 16, height: size.height), xRadius: 8, yRadius: 8).fill()
        label.draw(in: NSRect(origin: NSPoint(x: pad.width, y: pad.height), size: label.size))
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}

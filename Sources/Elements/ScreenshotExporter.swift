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
            await capture(MenuPanel().background(Color(nsColor: .windowBackgroundColor)), size: NSSize(width: 290, height: 330),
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

    /// The menu bar label as it looks on a light menu bar, with sample values.
    private static func menuBarStrip(to url: URL) {
        var s = SystemSnapshot()
        s.cpuPercent = 12; s.memoryUsedBytes = 5_500_000_000; s.temperatureC = 52; s.powerWatts = 20
        let strip = HStack(spacing: 8) {
            ForEach(Metric.allCases, id: \.self) { m in
                HStack(spacing: 2) {
                    Image(systemName: m.symbolName)
                    Text(StatsFormat.menuBarValue(m, s)).monospacedDigit()
                }
            }
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.black)
        .fixedSize()
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(Color(white: 0.93), in: RoundedRectangle(cornerRadius: 8))
        .padding(8)
        let renderer = ImageRenderer(content: strip)
        renderer.scale = 3
        if let img = renderer.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
    }
}

import SwiftUI

enum Page: String, CaseIterable, Identifiable {
    case keyboard, mouse, lighting, bluetooth, cleaner, storage, menuBar, general
    var id: String { rawValue }
    var title: String {
        switch self {
        case .keyboard: return "Keyboard"
        case .mouse: return "Mouse"
        case .lighting: return "Lighting"
        case .bluetooth: return "Bluetooth"
        case .cleaner: return "Cleaner"
        case .storage: return "Storage"
        case .menuBar: return "Menu Bar"
        case .general: return "General"
        }
    }
    var symbol: String {
        switch self {
        case .keyboard: return "keyboard"
        case .mouse: return "computermouse"
        case .lighting: return "light.max"
        case .bluetooth: return "antenna.radiowaves.left.and.right"
        case .cleaner: return "sparkles"
        case .storage: return "internaldrive"
        case .menuBar: return "menubar.rectangle"
        case .general: return "gearshape"
        }
    }
}

struct MainWindow: View {
    @ObservedObject var nav: Local<Page?>

    init(initialPage: Page = .keyboard) {
        nav = Local<Page?>(initialPage)
    }

    init(nav: Local<Page?>) {
        self.nav = nav
    }

    var body: some View {
        NavigationSplitView {
            List(Page.allCases, selection: $nav.value) { p in
                Label(p.title, systemImage: p.symbol).tag(p)
            }
            .navigationSplitViewColumnWidth(min: 150, ideal: 170, max: 220)
        } detail: {
            switch nav.value ?? .keyboard {
            case .keyboard: KeyboardPage()
            case .mouse: MousePage()
            case .lighting: LightingPage()
            case .bluetooth: BluetoothPage()
            case .cleaner: CleanerPage()
            case .storage: StoragePage()
            case .menuBar: MenuBarPage()
            case .general: GeneralPage()
            }
        }
        .frame(minWidth: 640, minHeight: 420)
    }
}

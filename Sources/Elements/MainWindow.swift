import SwiftUI

enum Page: String, CaseIterable, Identifiable {
    case keyboard, mouse, lighting, general
    var id: String { rawValue }
    var title: String {
        switch self {
        case .keyboard: return "Keyboard"
        case .mouse: return "Mouse"
        case .lighting: return "Lighting"
        case .general: return "General"
        }
    }
    var symbol: String {
        switch self {
        case .keyboard: return "keyboard"
        case .mouse: return "computermouse"
        case .lighting: return "light.max"
        case .general: return "gearshape"
        }
    }
}

struct MainWindow: View {
    @StateObject private var nav = Local<Page?>(.keyboard)

    var body: some View {
        NavigationSplitView {
            List(Page.allCases, selection: $nav.value) { p in
                Label(p.title, systemImage: p.symbol).tag(p)
            }
            .navigationSplitViewColumnWidth(min: 150, ideal: 170, max: 220)
        } detail: {
            switch nav.value ?? .keyboard {
            case .keyboard: Text("Keyboard").padding()
            case .mouse: Text("Mouse").padding()
            case .lighting: Text("Lighting").padding()
            case .general: GeneralPage()
            }
        }
        .frame(minWidth: 640, minHeight: 420)
    }
}

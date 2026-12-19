import CleanerKit
import SwiftUI
import UniformTypeIdentifiers

/// Main window: large & old files, duplicates, and the app uninstaller. Nothing is deleted outright:
/// what you pick goes to the Trash.
struct StoragePage: View {
    enum Tab: String, CaseIterable, Identifiable {
        case largeOld, duplicates, uninstall
        var id: String { rawValue }
        var title: String {
            switch self {
            case .largeOld: return "Large & old files"
            case .duplicates: return "Duplicates"
            case .uninstall: return "Uninstall apps"
            }
        }
    }

    @ObservedObject private var c = StorageController.shared
    @StateObject private var tab = Local(Tab.largeOld)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("", selection: $tab.value) {
                ForEach(Tab.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            if let m = c.message {
                Text(m).font(.caption).foregroundStyle(.secondary)
            }
            switch tab.value {
            case .largeOld: LargeOldView(c: c)
            case .duplicates: DuplicatesView(c: c)
            case .uninstall: UninstallView(c: c)
            }
        }
        .padding()
        .navigationTitle("Storage")
        .onDisappear { c.cancel() }
    }
}

private struct FileRow: View {
    let file: FoundFile
    @Binding var selected: Set<String>

    var body: some View {
        HStack(spacing: 8) {
            Toggle("", isOn: Binding(get: { selected.contains(file.id) },
                                     set: { if $0 { selected.insert(file.id) } else { selected.remove(file.id) } }))
                .toggleStyle(.checkbox).labelsHidden()
            Image(nsImage: NSWorkspace.shared.icon(forFile: file.url.path)).resizable().frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(file.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                Text(file.url.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
                     + " · last used " + file.lastUsed.formatted(date: .abbreviated, time: .omitted))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Text(CleanerPage.format(file.size)).monospacedDigit().foregroundStyle(.secondary)
            Button { NSWorkspace.shared.activateFileViewerSelecting([file.url]) } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.borderless).help("Show in Finder")
        }
    }
}

private struct LargeOldView: View {
    @ObservedObject var c: StorageController

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Larger than")
                TextField("MB", value: $c.largeMB, format: .number)
                    .frame(width: 70).multilineTextAlignment(.trailing)
                    .onSubmit { c.scanLargeOld() }
                Text("MB")
                Text("· also files over 10 MB not opened for a year, in Downloads, Desktop, Documents, Movies, Music and Pictures.")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                if c.scanningLargeOld { ProgressView().controlSize(.small) }
                Button(c.largeOldScanned ? "Search again" : "Search") { c.scanLargeOld() }.disabled(c.scanningLargeOld)
            }
            if c.largeOldScanned && c.largeOld.isEmpty && !c.scanningLargeOld {
                Text("Nothing large or old found.").foregroundStyle(.secondary)
            }
            List(c.largeOld) { f in FileRow(file: f, selected: $c.largeOldSelected) }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            HStack {
                let picked = c.largeOld.filter { c.largeOldSelected.contains($0.id) }
                Text(picked.isEmpty ? "Tick files to remove." : "\(picked.count) selected · \(CleanerPage.format(picked.reduce(0) { $0 + $1.size }))")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Move to Trash") { c.trashLargeOld() }.disabled(picked.isEmpty)
            }
        }
    }
}

private struct DuplicatesView: View {
    @ObservedObject var c: StorageController

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Identical files over 1 MB in your personal folders. The oldest copy of each is kept unticked.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                if c.scanningDuplicates { ProgressView().controlSize(.small) }
                Button(c.duplicatesScanned ? "Search again" : "Search") { c.scanDuplicates() }.disabled(c.scanningDuplicates)
            }
            if c.duplicatesScanned && c.duplicates.isEmpty && !c.scanningDuplicates {
                Text("No duplicates found.").foregroundStyle(.secondary)
            }
            List {
                ForEach(Array(c.duplicates.enumerated()), id: \.offset) { _, group in
                    Section("\(group.count) copies · \(CleanerPage.format(group.first?.size ?? 0)) each") {
                        ForEach(group) { f in FileRow(file: f, selected: $c.duplicatesSelected) }
                    }
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
            HStack {
                let picked = c.duplicates.flatMap { $0 }.filter { c.duplicatesSelected.contains($0.id) }
                Text(picked.isEmpty ? "Tick copies to remove. At least one copy of each file is always kept."
                                    : "\(picked.count) selected · \(CleanerPage.format(picked.reduce(0) { $0 + $1.size }))")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Move to Trash") { c.trashDuplicates() }.disabled(picked.isEmpty)
            }
        }
    }
}

private struct UninstallView: View {
    @ObservedObject var c: StorageController
    @StateObject private var dropTarget = Local(false)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let app = c.app {
                HStack(spacing: 10) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 40, height: 40)
                    VStack(alignment: .leading) {
                        Text(app.deletingPathExtension().lastPathComponent).font(.headline)
                        Text(app.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Button("Choose another") { c.clearApp() }
                }
                if let p = c.appProblem {
                    Text(p).foregroundStyle(.orange)
                } else {
                    Text("The app (\(CleanerPage.format(c.appSize))) and the ticked files below go to the Trash.")
                        .font(.caption).foregroundStyle(.secondary)
                    List(c.related) { r in
                        HStack {
                            Toggle("", isOn: Binding(get: { c.relatedSelected.contains(r.id) },
                                                     set: { if $0 { c.relatedSelected.insert(r.id) } else { c.relatedSelected.remove(r.id) } }))
                                .toggleStyle(.checkbox).labelsHidden()
                            Text(r.url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                                .lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(CleanerPage.format(r.size)).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                    .listStyle(.inset(alternatesRowBackgrounds: true))
                    HStack {
                        if c.appIsRunning {
                            Text("Quit the app before removing it.").foregroundStyle(.orange)
                            Button("Quit it") { c.quitApp() }
                        }
                        Spacer()
                        Button("Move to Trash") { c.uninstall() }.disabled(c.appIsRunning)
                    }
                }
            } else {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6]))
                    .foregroundStyle(dropTarget.value ? Color.accentColor : Color.secondary.opacity(0.5))
                    .frame(height: 70)
                    .overlay(Text("Drop an app here, or pick one below").foregroundStyle(.secondary))
                    .onDrop(of: [.fileURL], isTargeted: $dropTarget.value) { providers in
                        _ = providers.first?.loadObject(ofClass: URL.self) { url, _ in
                            guard let url else { return }
                            DispatchQueue.main.async { MainActor.assumeIsolated { c.choose(app: url) } }
                        }
                        return true
                    }
                List(c.installedApps, id: \.self) { app in
                    Button { c.choose(app: app) } label: {
                        HStack {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 18, height: 18)
                            Text(app.deletingPathExtension().lastPathComponent)
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .onAppear { if c.installedApps.isEmpty { c.loadInstalledApps() } }
            }
        }
    }
}

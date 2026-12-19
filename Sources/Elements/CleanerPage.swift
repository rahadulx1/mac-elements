import CleanerKit
import SwiftUI

struct CleanerPage: View {
    @ObservedObject private var c = CleanerController.shared
    @StateObject private var confirmClean = Local(false)

    static let trashFullDiskAccessHint = "Grant Full Disk Access to see the Trash"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                header
                if !c.hasFullDiskAccess && !ScreenshotExporter.isRunning { fullDiskAccessBanner }
                if c.isCleaning, let p = c.progress { progressBox(p) }
                if let r = c.lastReport { reportBox(r) }
            }
            .padding()
            Divider()
            if c.hasScanned {
                List {
                    ForEach(visibleCategories, id: \.self) { cat in
                        CategoryRow(category: cat, controller: c,
                                    pending: c.pending.contains(cat),
                                    hint: trashHint(cat))
                    }
                }
                .listStyle(.inset)
            } else {
                emptyState
            }
            Divider()
            footer.padding()
        }
        .navigationTitle("Cleaner")
        .onAppear { c.refreshFullDiskAccess() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            c.refreshFullDiskAccess()
        }
        .alert("Delete \(Self.format(c.selectedBytes))?", isPresented: $confirmClean.value) {
            Button("Delete", role: .destructive) { c.clean() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(confirmMessage)
        }
    }

    // MARK: - Sections

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Junk Cleaner").font(.headline)
                Text("Caches, logs and other files that apps rebuild on their own.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if c.isScanning {
                Button("Stop") { c.cancelScan() }
            } else {
                Button("Scan") { c.scan() }.disabled(c.isCleaning)
            }
        }
    }

    private var fullDiskAccessBanner: some View {
        HStack {
            Label("Grant Full Disk Access to find more", systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
            Spacer()
            Button("Open Settings") { c.openFullDiskAccessSettings() }
        }
        .padding(8)
        .background(.yellow.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
    }

    private func progressBox(_ p: CleanProgress) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(p.waitingForPassword ? "Cleaning system items…" : "Cleaning…")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(min(p.done, p.total)) of \(p.total)").monospacedDigit().foregroundStyle(.secondary)
            }
            ProgressView(value: Double(min(p.done, p.total)), total: Double(max(p.total, 1)))
            HStack {
                if p.waitingForPassword {
                    Text("Enter your password in the macOS prompt to continue.")
                } else if !p.current.isEmpty {
                    Text(p.current).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Text("Freed \(Self.format(p.freedBytes))").monospacedDigit()
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }

    private func reportBox(_ r: CleanReport) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if c.lastRunWasPreview {
                Text("Preview: \(Self.format(r.previewBytes)) would be removed. Nothing was deleted.")
                    .font(.subheadline.weight(.semibold))
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(r.preview.enumerated()), id: \.offset) { _, line in
                            Text(line).font(.caption.monospaced()).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.middle)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                    }
                }
                .frame(maxHeight: 140)
            } else {
                Text("Freed \(Self.format(r.freedBytes))" + (c.lastMemoryFreed.map { " · Memory freed \(Self.format($0))" } ?? ""))
                    .font(.subheadline.weight(.semibold))
            }
            ForEach(c.waitingGroups, id: \.name) { g in
                Label("Waiting for \(g.name) to quit · \(Self.format(g.bytes))", systemImage: "hourglass")
                    .font(.caption).foregroundStyle(.orange)
            }
            if r.adminCancelled {
                Text("Admin items skipped — password prompt was cancelled")
                    .font(.caption).foregroundStyle(.orange)
            }
            if !r.skipped.isEmpty {
                Text("Skipped:").font(.caption).foregroundStyle(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(r.skipped.enumerated()), id: \.offset) { _, s in
                            Text("\(s.item) — \(s.reason)").font(.caption).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .frame(maxHeight: 90)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "sparkles").font(.largeTitle).foregroundStyle(.secondary)
            Text("Scan to find caches, logs and other junk that's safe to remove.")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack {
            if c.isCleaning {
                ProgressView().controlSize(.small)
                Text("Cleaning…").foregroundStyle(.secondary)
            } else {
                Text("Selected: \(Self.format(c.selectedBytes))")
            }
            Spacer()
            Button("Preview") { c.clean(preview: true) }
                .help("List what Clean would remove, without deleting anything")
                .disabled(c.isScanning || c.isCleaning || c.selectedItems.isEmpty)
            Button("Clean") { confirmClean.value = true }
                .keyboardShortcut(.defaultAction)
                .disabled(c.isScanning || c.isCleaning || c.selectedItems.isEmpty)
        }
    }

    // MARK: - Helpers

    private var confirmMessage: String {
        var s = "Caches and logs are deleted permanently."
        if c.selectionNeedsAdmin { s += " macOS will ask for your password." }
        return s
    }

    /// While scanning every pending category shows (with a spinner); afterwards empty ones are hidden,
    /// except the Trash, which explains itself when Full Disk Access is missing.
    private var visibleCategories: [CategoryID] {
        CategoryID.allCases.filter { cat in
            c.pending.contains(cat) || !(c.results[cat] ?? []).isEmpty || trashHint(cat) != nil
        }
    }

    private func trashHint(_ cat: CategoryID) -> String? {
        guard cat == .trash, !c.hasFullDiskAccess, !c.pending.contains(cat),
              let items = c.results[cat], items.isEmpty else { return nil }
        return Self.trashFullDiskAccessHint
    }

    static func format(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .file)
    }

    /// Size text for one item: "size unknown" when unsized; "up to" for estimates (Docker images, pnpm).
    static func sizeText(_ item: CleanItem) -> String {
        guard let size = item.size else { return "size unknown" }
        let estimate = item.title.hasPrefix("Docker: dangling images") || item.title.hasPrefix("pnpm")
        return (estimate ? "up to " : "") + format(size)
    }

    /// A path-less delete/trash row is a placeholder explaining why a category is empty.
    static func isPlaceholder(_ item: CleanItem) -> Bool {
        guard item.paths.isEmpty else { return false }
        switch item.action {
        case .deleteContents, .trash: return true
        case .command, .deleteSnapshot: return false
        }
    }
}

private struct CategoryRow: View {
    let category: CategoryID
    @ObservedObject var controller: CleanerController
    let pending: Bool
    let hint: String?

    private var items: [CleanItem] { controller.results[category] ?? [] }
    private var realItems: [CleanItem] { items.filter { !CleanerPage.isPlaceholder($0) } }
    private var placeholders: [CleanItem] { items.filter(CleanerPage.isPlaceholder) }
    private var enabledItems: [CleanItem] { realItems.filter { $0.disabledReason == nil } }
    private var needsAdmin: Bool { realItems.contains(where: CleanerController.isAdmin) }

    var body: some View {
        if items.isEmpty {
            label
        } else {
            DisclosureGroup {
                ForEach(placeholders) { p in
                    Text(p.disabledReason ?? p.title).font(.caption).foregroundStyle(.secondary)
                }
                ForEach(realItems) { ItemRow(item: $0, controller: controller) }
            } label: {
                label
            }
        }
    }

    private var label: some View {
        HStack(spacing: 6) {
            Toggle(category.title, sources: enabledItems.map(binding), isOn: \.self)
                .labelsHidden()
                .disabled(enabledItems.isEmpty || controller.isCleaning)
            Text(category.title)
            if needsAdmin { Text("(admin)").font(.caption).foregroundStyle(.secondary) }
            if category == .leftovers && !realItems.isEmpty {
                Text("(review)").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if pending {
                ProgressView().controlSize(.small)
            } else if let hint {
                Text(hint).font(.caption).foregroundStyle(.secondary)
            } else if realItems.isEmpty, let p = placeholders.first {
                Text(p.disabledReason ?? p.title).font(.caption).foregroundStyle(.secondary)
            } else {
                Text(sizeText).monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }

    private var sizeText: String {
        let sized = realItems.compactMap(\.size)
        if sized.isEmpty { return "size unknown" }
        return CleanerPage.format(sized.reduce(0, &+))
    }

    private func binding(_ item: CleanItem) -> Binding<Bool> {
        Binding(get: { controller.selected.contains(item.id) },
                set: { on in
                    if on { controller.selected.insert(item.id) } else { controller.selected.remove(item.id) }
                })
    }
}

private struct ItemRow: View {
    let item: CleanItem
    @ObservedObject var controller: CleanerController

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Toggle(item.title, isOn: Binding(
                get: { controller.selected.contains(item.id) && item.disabledReason == nil },
                set: { on in
                    if on { controller.selected.insert(item.id) } else { controller.selected.remove(item.id) }
                }))
                .labelsHidden()
                .disabled(item.disabledReason != nil || controller.isCleaning)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).lineLimit(1).truncationMode(.middle)
                if let reason = item.disabledReason {
                    Text(reason).font(.caption).foregroundStyle(.secondary)
                } else if item.waitsForQuit {
                    Text("Open: cleaned automatically after it quits").font(.caption).foregroundStyle(.orange)
                }
            }
            .help(item.paths.first?.path ?? item.title)
            Spacer()
            Text(CleanerPage.sizeText(item)).monospacedDigit().foregroundStyle(.secondary)
        }
        .opacity(item.disabledReason == nil ? 1 : 0.6)
    }
}

import AppKit
import SwiftUI

struct FolderLensView: View {
    let model: Storage
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var scope: URL?
    @State private var request: UUID?
    @State private var snapshot: FolderLens.Snapshot?
    @State private var baseline: LensBaseline?
    @State private var trail: [LensNode] = []
    @State private var message: String?

    private var lens: FolderLens { FolderLens(home: Locations.account, device: model.locations.device) }
    private var currentPath: String { ([scope?.path ?? ""] + trail.map(\.name)).joined(separator: "/") }

    var body: some View {
        VStack(spacing: 12) {
            if let message {
                Label(message, systemImage: "info.circle")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let snapshot {
                contents(snapshot, folder: trail.last ?? snapshot.root)
            } else if request != nil {
                ProgressView("Measuring folder…").frame(maxWidth: .infinity, minHeight: 140)
                Button("Cancel", action: stop).keyboardShortcut(.cancelAction)
            } else {
                welcome
            }
        }
        .onAppear {
            if let data = UserDefaults.standard.data(forKey: LensBaseline.key) {
                baseline = try? JSONDecoder().decode(LensBaseline.self, from: data)
            }
        }
        .task(id: request) {
            guard let request, let scope else { return }
            let result = await Self.read(lens, path: scope.path)
            guard !Task.isCancelled, self.request == request else { return }
            self.request = nil
            if let result { snapshot = result }
            else {
                stop()
                message = "Can’t measure this location. Choose a local folder inside your home."
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSPopover.didCloseNotification)) { _ in stop() }
        .onDisappear(perform: stop)
    }

    @concurrent nonisolated private static func read(_ lens: FolderLens, path: String) async -> FolderLens.Snapshot? {
        lens.measure(path)
    }

    private var welcome: some View {
        VStack(spacing: 14) {
            Image(systemName: "folder.badge.magnifyingglass")
                .font(.system(size: 42, weight: .medium)).foregroundStyle(Color.accentColor)
                .accessibilityHidden(true).padding(.top, 8)
            Text("What’s taking up space?").font(.system(size: 19, weight: .semibold))
            Text("Choose one local folder to see its largest files and subfolders. You can save the sizes to compare later.")
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .font(.body).foregroundStyle(.secondary).padding(.horizontal, 12)
            Button(action: choose) {
                Text("Choose Folder…").font(.system(size: 14, weight: .semibold))
            }.buttonStyle(ActionStyle()).disabled(!model.idle)
            Text("Access ends when you leave this view. This check reads metadata only.")
                .font(.callout).multilineTextAlignment(.center).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if baseline != nil {
                Button("Forget saved sizes", action: forget).buttonStyle(.link)
            }
        }
    }

    private func contents(_ scan: FolderLens.Snapshot, folder: LensNode) -> some View {
        let comparison = baseline.flatMap { $0.matches(scan) ? $0 : nil }
        let rows = folder.folders ?? []
        return VStack(spacing: 10) {
            HStack(spacing: 8) {
                if !trail.isEmpty {
                    Button { trail.removeLast() } label: { Image(systemName: "arrow.turn.up.left") }
                        .buttonStyle(.plain).help("Up one folder").accessibilityLabel("Up one folder")
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(folder.name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                        .accessibilityAddTraits(.isHeader)
                    HStack(spacing: 6) {
                        Text(space(folder.bytes)).font(.title2.weight(.semibold)).monospacedDigit()
                        if let comparison, let change = comparison.change(for: folder) {
                            delta(change)
                        }
                    }
                }
                Spacer(minLength: 4)
                Button(action: refresh) { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.plain).help("Measure again").accessibilityLabel("Measure again")
                Menu {
                    Button("Choose Another Folder…", action: choose)
                    Divider()
                    Button(baseline == nil ? "Save Folder Sizes" : "Replace Saved Sizes") {
                        remember(scan)
                    }.disabled(scan.partial)
                    if baseline != nil { Button("Forget Saved Sizes", action: forget) }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Folder options")
            }
            if rows.isEmpty {
                Text("No local files to show.").foregroundStyle(.secondary).padding(.vertical, 22)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows) { item in
                            if item.id != rows.first?.id { Divider().padding(.leading, 35) }
                            row(item, within: folder.bytes, change: comparison?.change(for: item))
                        }
                    }
                }
                .frame(height: min(212, CGFloat(rows.count) * 53))
                .scrollBounceBehavior(.basedOnSize)
                .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 14))
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .id(folder.id)
                .transition(still ? .identity : .opacity)
            }
            VStack(alignment: .leading, spacing: 4) {
                if scan.partial {
                    Text("Partial total. Some items were unavailable, skipped or beyond the scan limit.")
                } else if let comparison {
                    Text("Compared with " + comparison.date.formatted(date: .abbreviated, time: .shortened) + ".")
                } else {
                    Text("Save sizes to compare later. Folder names and paths stay out of the saved data.")
                }
                Text((folder.totalRows > rows.count ? "Largest 100 shown. " : "") +
                     "Known full clones count once. Other shared blocks can inflate estimates.")
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .font(.system(size: 11.5)).foregroundStyle(.secondary)
            HStack {
                if !scan.partial && comparison == nil {
                    Button(baseline == nil ? "Save sizes" : "Replace saved sizes") { remember(scan) }
                } else {
                    Button("Choose another…", action: choose)
                }
                Spacer()
                Button("Stop checking", action: stop)
            }.buttonStyle(.link).font(.callout)
        }
    }

    private func row(_ node: LensNode, within bytes: Int64, change: Int64?) -> some View {
        let ratio = CGFloat(node.bytes) / CGFloat(max(bytes, 1))
        return HStack(spacing: 5) {
            Button {
                if node.isFolder { trail.append(node) }
                else { reveal(node) }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: node.isFolder ? "folder.fill" : "doc")
                        .foregroundStyle(node.isFolder ? Color.accentColor : Color.secondary)
                        .frame(width: 17)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 4) {
                            Text(node.name).font(.system(size: 12.5, weight: .medium))
                                .lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 0)
                            if let change, change != 0 { delta(change) }
                            Text(node.shared && node.bytes == 0 ? "Shared" : space(node.bytes))
                                .font(.callout).monospacedDigit().fixedSize()
                                .help(node.shared ? "This file’s data is counted with another copy." : "Estimated disk use")
                        }
                        GeometryReader { area in
                            Capsule().fill(.primary.opacity(0.08))
                                .overlay(alignment: .leading) {
                                    Capsule().fill(Color.accentColor).frame(width: area.size.width * ratio)
                                }
                        }.frame(height: 3).accessibilityHidden(true)
                    }
                    if node.isFolder {
                        Image(systemName: "chevron.right").font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: 52).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityElement(children: .combine)
            .accessibilityHint(node.isFolder ? "Inspect folder" : "Show in Finder")
            .help(node.name)
            Button { reveal(node) } label: {
                Image(systemName: "arrow.up.forward.square").frame(width: 23, height: 28)
            }.buttonStyle(.plain).foregroundStyle(.secondary)
                .help("Show in Finder").accessibilityLabel("Show " + node.name + " in Finder")
        }.padding(.horizontal, 10)
    }

    private func delta(_ bytes: Int64) -> some View {
        Text(bytes == 0 ? "Unchanged" : (bytes > 0 ? "+" : "−") + space(abs(bytes)))
            .font(.caption.weight(.medium)).monospacedDigit()
            .foregroundStyle(bytes > 0 ? Color.primary : Color.secondary).fixedSize()
    }

    private func reveal(_ node: LensNode) {
        let path = currentPath + "/" + node.name
        guard scope != nil, node.matches(path, on: lens.device) else {
            message = "The item changed. Measure this folder again."
            return
        }
        model.reveal(path)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = false
        panel.resolvesAliases = false
        panel.prompt = "Measure"
        panel.message = "Choose one local folder inside your home. macOS grants read and write access. This check only measures sizes."
        model.panelActive?(true)
        defer { model.panelActive?(false) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        stop()
        guard url.isFileURL, lens.allows(url.path) else {
            url.stopAccessingSecurityScopedResource()
            message = "Choose a local subfolder. Home, Library and cloud locations are excluded."
            return
        }
        scope = url
        refresh()
    }

    private func refresh() {
        message = nil
        trail = []
        snapshot = nil
        request = UUID()
    }

    private func stop() {
        request = nil
        trail = []
        snapshot = nil
        message = nil
        scope?.stopAccessingSecurityScopedResource()
        scope = nil
    }

    private func remember(_ scan: FolderLens.Snapshot) {
        guard let point = LensBaseline(scan), let data = try? JSONEncoder().encode(point) else { return }
        UserDefaults.standard.set(data, forKey: LensBaseline.key)
        baseline = point
    }

    private func forget() {
        UserDefaults.standard.removeObject(forKey: LensBaseline.key)
        baseline = nil
    }
}

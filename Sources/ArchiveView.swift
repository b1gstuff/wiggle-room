import AppKit
import SwiftUI

struct ArchiveView: View {
    @Bindable var model: Storage
    @State private var days = 30
    @State private var access: URL?
    @State private var review: ArchiveReview?
    @State private var findings = ArchiveReview.Findings()
    @State private var selected = Set<String>()
    @State private var recoveries: [ArchiveReview.Recovery] = []
    @State private var report: String?
    @State private var checking: Task<ArchiveReview.Findings, Never>?
    @State private var problem: String?
    @State private var leaving = false

    private var chosen: [Entry] { findings.items.filter { selected.contains($0.path) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            if let review {
                Text(review.source.rawValue).font(.system(size: 19, weight: .semibold))
                if !model.idle {
                    VStack(spacing: 12) {
                        Text(checking == nil ? "Updating files…" : "Checking older files…")
                        if let checking { Button("Stop") { checking.cancel() } }
                    }.frame(maxWidth: .infinity, minHeight: 125)
                } else if let report {
                    note(report)
                    if !recoveries.isEmpty {
                        Button("Undo move to Trash") { undo(review) }.buttonStyle(ActionStyle())
                    }
                } else {
                    results(review)
                }
                if model.idle {
                    Button("Stop checking this folder") { end() }
                        .buttonStyle(.plain).foregroundStyle(.secondary).font(.callout)
                        .frame(maxWidth: .infinity)
                }
            } else {
                chooser
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSPopover.didCloseNotification)) { _ in leave() }
        .onDisappear(perform: leave)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private var chooser: some View {
        VStack(alignment: .leading, spacing: 13) {
            note("Choose one location. Review individual files before moving them to Trash.")
            Picker("Older than", selection: $days) {
                ForEach(ArchiveReview.ages, id: \.self) { Text("\($0) days").tag($0) }
            }
            .pickerStyle(.menu)
            VStack(spacing: 0) {
                ForEach([ArchiveReview.Source.xcode,.logs,.gradle,.code,.cursor]) { source in
                    if source != .xcode { Divider().padding(.leading, 40) }
                    Button {
                        choose(source)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: icon(source)).frame(width: 19).foregroundStyle(.secondary)
                            Text(source.rawValue).fontWeight(.medium)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 12).frame(height: 40).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("~/" + source.relative)
                }
            }.background(.primary.opacity(0.048), in: RoundedRectangle(cornerRadius: 15))
            note(problem ?? "Finish any builds or installs first. These checks stay out of automatic cleanup.")
        }
        .disabled(!model.idle)
    }

    private func icon(_ source: ArchiveReview.Source) -> String {
        switch source {
        case .xcode, .modules: "hammer"
        case .logs: "doc.text"
        case .gradle, .bottles: "shippingbox"
        case .code, .cursor: "puzzlepiece.extension"
        }
    }

    @ViewBuilder private func results(_ review: ArchiveReview) -> some View {
        if let message = findings.message { note(message) }
        if findings.items.isEmpty {
            if findings.message == nil { note("No matching files over \(days) days old.") }
            Button("Check again") { scan(review) }.buttonStyle(ActionStyle())
        } else {
            note(review.source.impact)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(findings.items, id: \.path) { item in
                        if item.path != findings.items.first?.path { Divider().padding(.leading, 33) }
                        row(item, review)
                    }
                }
            }.frame(height: min(174, CGFloat(findings.items.count) * 58))
                .scrollBounceBehavior(.basedOnSize)
                .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 13))
            HStack {
                Button(selected.count == findings.items.count ? "Deselect all" : "Select all") {
                    selected = selected.count == findings.items.count ? [] : Set(findings.items.map(\.path))
                }.buttonStyle(.link)
                Spacer()
                Text("\(selected.count) selected · " + space(chosen.reduce(0) { $0 + $1.stamp.allocated }))
                    .monospacedDigit().foregroundStyle(.secondary)
            }.font(.callout)
            Button("Move to Trash…") { approve(review) }.buttonStyle(ActionStyle()).disabled(selected.isEmpty)
        }
    }

    private func row(_ item: Entry, _ review: ArchiveReview) -> some View {
        HStack(spacing: 7) {
            Toggle(isOn: Binding(get: { selected.contains(item.path) }, set: { on in
                if on { selected.insert(item.path) } else { selected.remove(item.path) }
            })) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name).lineLimit(1).truncationMode(.middle).fontWeight(.medium)
                    Text(item.parent == review.root ? "Over \(days) days old" : String(item.parent.dropFirst(review.root.count + 1)))
                        .lineLimit(1).truncationMode(.middle).font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.toggleStyle(.checkbox).help(item.path)
            Text(space(item.stamp.allocated)).monospacedDigit().font(.callout).foregroundStyle(.secondary)
            Button { if item.unchanged { model.reveal(item.path) } } label: {
                Image(systemName: "arrow.up.forward.square").frame(width: 22, height: 28)
            }.buttonStyle(.plain).help("Show in Finder").accessibilityLabel("Show " + item.name + " in Finder")
        }.padding(.horizontal, 11).frame(height: 57)
    }

    private func choose(_ source: ArchiveReview.Source) {
        guard model.idle, model.page == .archive else { return }
        problem = nil
        let path = Locations.account + "/" + source.relative
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.resolvesAliases = false
        panel.prompt = "Check Folder"
        panel.message = "Select ~/\(source.relative) to grant read and write access for this review. You approve any move to Trash."
        panel.directoryURL = URL(fileURLWithPath: path, isDirectory: true)
        model.panelActive?(true)
        defer { model.panelActive?(false) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard model.page == .archive, let session = ArchiveReview(source, selection: url.path, days: days) else {
            url.stopAccessingSecurityScopedResource()
            problem = "Choose ~/\(source.relative) itself. If it’s missing, skip this check."
            return
        }
        leaving = false
        review = session
        access = url
        scan(session)
    }

    private func scan(_ session: ArchiveReview) {
        guard model.idle else { return }
        model.stage = .reviewing
        selected = []
        let task = Task.detached(priority: .utility) { session.find() }
        checking = task
        Task {
            let result = await task.value
            checking = nil
            model.stage = .idle
            if !task.isCancelled && model.page == .archive && !leaving { findings = result }
            else { end() }
        }
    }

    private func approve(_ session: ArchiveReview) {
        let files = chosen
        guard model.idle, model.page == .archive, !files.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = files.count == 1 ? "Move this file to Trash?" : "Move \(files.count) files to Trash?"
        let names = files.prefix(5).map(\.name).joined(separator: "\n")
        let bytes = space(files.reduce(Int64(0)) { $0 + $1.stamp.allocated })
        alert.informativeText = "\(session.source.rawValue) · \(bytes)\n\(session.source.impact) Trash still uses disk space.\n\n"
            + names + (files.count > 5 ? "\n… and \(files.count - 5) more" : "")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Move to Trash")
        model.panelActive?(true)
        guard alert.runModal() == .alertSecondButtonReturn, model.page == .archive, !leaving else {
            model.panelActive?(false)
            return
        }
        model.stage = .reviewing
        Task {
            defer { model.panelActive?(false) }
            let result = await Task.detached(priority: .utility) { session.move(files) }.value
            let skipped = files.count - result.count
            let detail = skipped > 0 ? " Skipped \(skipped) files that changed, were busy or couldn’t be moved." : ""
            if result.mismatch {
                report = "Stopped after \(result.count) confirmed moves. A file in Trash didn’t match the review. Check Finder’s Trash before emptying it."
            } else if result.count == 0 {
                report = "No files moved. Check the folder again after closing related apps."
            } else {
                let restored = result.recoverable.count == result.count
                recoveries = restored ? result.recoverable : []
                report = "macOS moved \(result.count) \(result.count == 1 ? "file" : "files") (\(space(result.bytes))) to Trash." + detail
                    + " Space stays in use until you empty Trash. " + (restored ? "You can undo this move here until you leave the review." : "Use Put Back in Finder to restore files.")
            }
            model.stage = .idle
            model.updateDisk()
            if model.page != .archive || leaving { end() }
        }
    }

    private func undo(_ review: ArchiveReview) {
        guard model.idle, model.page == .archive, !recoveries.isEmpty else { return }
        model.stage = .reviewing
        let batch = recoveries
        model.panelActive?(true)
        Task {
            defer { model.panelActive?(false) }
            let count = await Task.detached(priority: .utility) { review.restore(batch) }.value
            report = "Restored \(count) of \(batch.count) files." + (count < batch.count ? " Check the rest in Finder’s Trash. Existing files are kept." : "")
            recoveries = []
            model.stage = .idle
            model.updateDisk()
            if model.page != .archive || leaving { end() }
        }
    }

    private func leave() {
        leaving = true
        checking?.cancel()
        if model.idle { end() }
    }

    private func end() {
        access?.stopAccessingSecurityScopedResource()
        access = nil
        review = nil
        findings = ArchiveReview.Findings()
        selected = []
        recoveries = []
        problem = nil
        report = nil
    }
}

import SwiftUI
import AppKit
import ServiceManagement

enum Page: Hashable {
    case weekly, home, included, busy, more, cloud, settings, report, consent
    case downloads, developers, tools, reviewHelp, lens, archive, forecast, goals, system, timeline, selection

    var parent: Page {
        switch self {
        case .cloud, .downloads, .developers, .tools, .reviewHelp, .archive, .lens: .more
        case .weekly, .consent: .settings
        case .goals, .system, .timeline: .forecast
        case .selection: .forecast
        default: .home
        }
    }

    var depth: Int { self == .home ? 0 : (parent == .home ? 1 : 2) }
}
enum WorkStep: Equatable { case idle, scanning, planning, cleaning, reviewing }

@MainActor @Observable
final class Storage {
    let insight: Insight
    let upkeep: WeeklyStore
    var page: Page = .home
    var goingBack = false
    var keyboardNavigation = false
    var stage: WorkStep = .idle
    var detail = ""
    var scan: Scan?
    var capacity: Capacity? = Capacity.read()
    var selected: Set<String> = []
    var cloud: [Suggestion] = []
    var cloudErrors: [String] = []
    var error: String?
    var last: Receipt?
    var excluded: Set<Kind> = []
    var ready: [Line] = []
    var held: [Line] = []
    var codex: Bool { didSet { prefs.set(codex, forKey: "codex") } }
    var number: Bool { didSet { prefs.set(number, forKey: "number"); statusChanged?() } }
    var downloadsURL: URL?
    var toolsURL: URL?
    private var cloudURLs: [URL] = []
    var hasLogin: Bool { didSet { prefs.set(hasLogin, forKey: "plannerLogin") } }
    var signingIn = false
    var deviceCode: String?
    var downloads: Bool { downloadsURL != nil }
    @ObservationIgnored private var connecting: Task<Void,Never>?
    var launches = SMAppService.mainApp.status == .enabled
    var pendingLogin = SMAppService.mainApp.status == .requiresApproval
    var panelActive: ((Bool) -> Void)?
    var statusChanged: (() -> Void)?
    @ObservationIgnored private var work: Task<Void, Never>?
    private let prefs: UserDefaults

    init(prefs: UserDefaults = .standard) {
        self.prefs = prefs
        insight = Insight(prefs)
        upkeep = WeeklyStore(prefs)
        prefs.register(defaults: ["number": true])
        number = prefs.bool(forKey: "number")
        hasLogin = prefs.bool(forKey: "plannerLogin")
        codex = prefs.bool(forKey: "codex") && prefs.bool(forKey: "plannerLogin")
        if let data = prefs.data(forKey: "last") { last = try? JSONDecoder().decode(Receipt.self, from: data) }
        excluded = Set((prefs.stringArray(forKey: "excluded") ?? []).compactMap(Kind.init(rawValue:)))
    }

    var idle: Bool { stage == .idle }
    var locations: Locations { Locations(downloads: downloads, tools: toolsURL?.path) }
    var included: [Line] { ready.filter { !excluded.contains($0.kind) } }
    var amount: Int64 { included.reduce(0) { $0 + $1.bytes } }
    var inUse: Int64 { held.reduce(0) { $0 + $1.bytes } }
    var more: [Suggestion] { scan?.extras ?? [] }
    func items(for screen: Page) -> [Suggestion] {
        switch screen {
        case .cloud: cloud
        case .downloads: more.filter { $0.reason == .installer || $0.reason == .duplicate }
        case .tools: more.filter { $0.reason.isFolder }
        default: []
        }
    }
    var reviewItems: [Suggestion] { items(for: page) }
    var choices: [Suggestion] { reviewItems.filter { selected.contains($0.id) } }
    var next: Int64? {
        guard let capacity else { return nil }
        return min(capacity.total, capacity.free + amount)
    }
    var working: String {
        switch stage {
        case .scanning: "Checking caches…"
        case .planning: "Asking Codex…"
        case .reviewing: "Checking files…"
        case .cleaning: detail.isEmpty ? "Cleaning up…" : detail
        case .idle: ""
        }
    }

    var targetGap: Int64 {
        guard let cap = capacity else { return 0 }
        return max(0, insight.target(cap) - cap.free)
    }
    var suggested: Set<Kind> { StorageFacts.pick(included, shortfall: targetGap) }

    func shareText(for kinds: Set<Kind>) -> String {
        let info = Plan.Request(ready: included.filter { kinds.contains($0.kind) }, busy: held, free: capacity?.free ?? 0)
        return "Review these anonymous storage groups. Explain rebuild costs and propose a safe order. Do not run tools, access files or delete anything.\n" +
            "Free: " + info.wire.free + "\nSelected:\n" + info.wire.lines(info.wire.ready, "A") +
            "\nIn use (leave alone):\n" + info.wire.lines(info.wire.busy, "B")
    }

    func updateDisk(force: Bool = false, totals: [Line]? = nil) {
        capacity = Capacity.read()
        insight.observe(capacity, rows: totals, force: force)
        statusChanged?()
    }

    func open() {
        updateDisk(force: true)
        if idle && page != .report && !signingIn {
            go(.home)
            if let scan, Date().timeIntervalSince(scan.checked) < 120 { return }
            refresh()
        }
    }

    func go(_ destination: Page) {
        error = nil
        selected = []
        if destination != .consent && signingIn { cancelSignIn() }
        if destination != .cloud {
            cloud = []; cloudErrors = []
            cloudURLs.forEach { $0.stopAccessingSecurityScopedResource() }
            cloudURLs = []
        }
        goingBack = destination.depth < page.depth
        keyboardNavigation = NSApp?.currentEvent?.type == .keyDown
        page = destination
    }

    func toggle(_ kind: Kind) {
        if !excluded.insert(kind).inserted { excluded.remove(kind) }
        prefs.set(excluded.map(\.rawValue), forKey: "excluded")
    }

    static func runScan(_ locations: Locations) async -> Scan {
        await Task.detached(priority: .utility) { Scanner(locations: locations).scan() }.value
    }

    func setScan(_ scan: Scan) {
        self.scan = scan
        ready = scan.lines(blocked: false)
        held = scan.lines(blocked: true)
        selected = []
        updateDisk(force: true, totals: scan.incomplete ? nil : ready + held)
    }

    func refresh() {
        guard idle else { return }
        error = nil
        stage = .scanning
        let paths = locations
        work = Task {
            let new = await Self.runScan(paths)
            setScan(new)
            stage = .idle
            work = nil
        }
    }

    func clean() { clean(kinds: Set(included.map(\.kind))) }

    func clean(kinds: Set<Kind>) {
        let chosen = included.filter { kinds.contains($0.kind) }
        guard idle, let scan, !chosen.isEmpty, chosen.count == kinds.count else { return }
        guard (0...120).contains(Date().timeIntervalSince(scan.checked)) else {
            refresh()
            error = "Updating the estimate. Check the new amount before cleaning."
            return
        }
        let paths = locations, useCodex = codex
        let request = Plan.Request(ready: chosen, busy: held, free: capacity?.free ?? 0)
        stage = useCodex ? .planning : .cleaning
        detail = ""
        work = Task { [self] in
            let plan = await Task.detached(priority: .userInitiated) {
                CodexPlanner.resolve(request, enabled: useCodex)
            }.value
            stage = .cleaning
            let receipt = await Task.detached(priority: .utility) { [weak self] in
                Cleaner(locations: paths).clean(scan: scan, plan: plan, progress: { kind in
                    Task { @MainActor [weak self] in self?.detail = "Clearing " + kind.title + "…" }
                })
            }.value
            await finish(receipt)
        }
    }

    private func finish(_ result: Receipt) async {
        last = result
        if let data = try? JSONEncoder().encode(result) { prefs.set(data, forKey: "last") }
        updateDisk()
        go(.report)
        stage = .scanning
        let new = await Self.runScan(locations)
        setScan(new)
        stage = .idle
        work = nil
    }

    func chooseFolder(_ path: String, forTools: Bool = false) {
        guard idle else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.resolvesAliases = false
        panel.prompt = "Check Folder"
        panel.message = "Choose only " + (path as NSString).lastPathComponent +
            ". Wiggle Room can read and write here until you stop checking or quit. You approve any move to Trash."
        panel.directoryURL = URL(fileURLWithPath: path, isDirectory: true)
        panelActive?(true)
        defer { panelActive?(false) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let valid = forTools ? ToolFolders(locations: locations).choices.contains { $0.1 == path } :
            path == Locations.account + "/Downloads"
        guard valid, url.path == path, Files.isDirectory(path, on: locations.device) else {
            url.stopAccessingSecurityScopedResource()
            error = "Select the requested folder itself. No files were changed."
            return
        }
        if forTools {
            toolsURL?.stopAccessingSecurityScopedResource()
            toolsURL = url
        } else { downloadsURL = url }
        go(forTools ? .tools : .downloads)
        refresh()
    }

    func stopReview(_ tools: Bool) {
        guard idle else { return }
        if tools { toolsURL?.stopAccessingSecurityScopedResource(); toolsURL = nil }
        else { downloadsURL?.stopAccessingSecurityScopedResource(); downloadsURL = nil }
        go(.more)
        refresh()
    }

    func chooseCloudFiles() {
        guard idle else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.resolvesAliases = false
        panel.prompt = "Check Files"
        panel.message = "Pick iCloud files or a folder. In folders, Wiggle Room checks only the top level for files of at least 10 MB unused for 14 days."
        panel.directoryURL = URL(fileURLWithPath: Locations.account + "/Library/Mobile Documents/com~apple~CloudDocs")
        panelActive?(true)
        defer { panelActive?(false) }
        guard panel.runModal() == .OK else { return }
        cloudURLs = panel.urls
        let urls = cloudURLs.map(\.path), config = locations
        stage = .reviewing
        work = Task {
            let found = await Task.detached(priority: .utility) { Review(locations: config).cloudFiles(urls) }.value
            go(.cloud)
            cloud = found.items
            cloudErrors = found.errors
            selected = Set(cloud.map(\.id)).intersection(urls)
            stage = .idle
            work = nil
        }
    }

    func confirmReview() {
        let selection = choices, offload = page == .cloud
        guard [.downloads, .tools, .cloud].contains(page), !selection.isEmpty, idle else { return }
        let paths = locations
        let bytes = selection.reduce(Int64(0)) { $0 + $1.file.stamp.allocated }
        let alert = NSAlert()
        let count = selection.count == 1 ? "1 item" : "\(selection.count) items"
        alert.messageText = offload ? "Remove local downloads for \(count)?" : "Move \(count) to Trash?"
        alert.informativeText = (offload
            ? "Keep the iCloud copies and remove up to \(space(bytes)) from this Mac. You’ll need internet to download them again."
            : "These files take up \(space(bytes)). Space stays in use until you empty Trash yourself.") +
            "\n\n" + selection.prefix(5).map(\.file.name).joined(separator: "\n") +
            (selection.count > 5 ? "\n… and \(selection.count - 5) more" : "")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: offload ? "Remove Downloads" : "Move to Trash")
        panelActive?(true)
        let answer = alert.runModal()
        panelActive?(false)
        guard answer == .alertSecondButtonReturn else { return }
        stage = .reviewing
        work = Task {
            let result = await Task.detached(priority: .utility) { Cleaner(locations: paths).review(selection) }.value
            await finish(result)
        }
    }

    func toggleLogin() {
        do {
            if launches { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch { self.error = "Couldn’t change login settings. Check Login Items in System Settings." }
        launches = SMAppService.mainApp.status == .enabled
        pendingLogin = SMAppService.mainApp.status == .requiresApproval
    }

    func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    // This path is reachable only from the consent screen. Status and device
    // login run in the helper. No credentials are returned to the menu app.
    func connect() {
        guard !signingIn else { return }
        error = nil
        signingIn = true
        connecting = Task {
            defer { if !Task.isCancelled { signingIn = false; deviceCode = nil; connecting = nil } }
            guard let link = await Task.detached(operation: { Link() }).value else {
                if !Task.isCancelled { error = "Couldn’t verify the planner. Rebuild Wiggle Room from a trusted copy." }
                return
            }
            func ask(_ action: String) async -> String {
                await Task.detached { link.message(action) }.value
            }
            var answer = await ask("status")
            if Task.isCancelled { return }
            if answer == "signedOut" { answer = await ask("begin") }
            while answer == "pending" || answer.hasPrefix("code ") {
                if Task.isCancelled { _ = await ask("cancel"); return }
                if answer.hasPrefix("code ") { deviceCode = String(answer.dropFirst(5)) }
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { _ = await ask("cancel"); return }
                answer = await ask("poll")
            }
            guard !Task.isCancelled else { return }
            if answer == "connected" {
                signingIn = false
                hasLogin = true
                codex = true
                go(.settings)
            } else {
                error = "Couldn’t connect. Check ChatGPT in Applications, device login availability and Wiggle Room’s install location. Local cleanup still works."
            }
        }
    }

    func cancelSignIn() {
        connecting?.cancel()
        connecting = nil
        signingIn = false
        deviceCode = nil
    }

    func disconnect() {
        guard idle else { return }
        codex = false
        stage = .reviewing
        Task {
            let removed = await Task.detached { Link()?.message("logout") == "signedOut" }.value
            stage = .idle
            if removed { hasLogin = false }
            if !removed { error = "Planning is off. Couldn’t verify sign-out. Retry with ChatGPT installed." }
        }
    }
}

import AppKit
import SwiftUI
import IOKit.ps

@MainActor @Observable
final class WeeklyStore {
    private let prefs: UserDefaults
    private(set) var plan: Weekly?
    private(set) var report: String?
    private static let key = "weekly.consent.v1"
    init(_ prefs: UserDefaults) {
        self.prefs = prefs
        // Ignore command-line defaults for maintenance authorization.
        guard prefs === UserDefaults.standard, let id = Bundle.main.bundleIdentifier,
              id == "local.wiggleroom.StorageMenu", let persisted = prefs.persistentDomain(forName: id),
              let data = persisted[Self.key] as? Data,
              let value = try? JSONDecoder().decode(Weekly.self, from: data), value.valid else { return }
        plan = value
        report = persisted["weekly.report"] as? String
    }
    private func persist(_ rule: Weekly?) {
        guard let rule, rule.valid, let data = try? JSONEncoder().encode(rule) else {
            prefs.removeObject(forKey:Self.key)
            plan = nil
            return
        }
        prefs.set(data,forKey:Self.key)
        plan = rule
    }
    func stop() { persist(nil) }
    func schedule(_ value: Weekly) {
        var copy = value
        copy.next = Date().addingTimeInterval(Weekly.week)
        persist(copy)
    }
    private static func onPower() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return false }
        return (source as String) == kIOPSACPowerValue
    }

    func runIfDue(_ storage: Storage) -> Bool {
        let now = Date()
        guard storage.idle, var job = plan, job.next <= now, job.due(now,pluggedIn: Self.onPower()) else { return false }
        // Advance before scanning so a restart cannot repeat a batch.
        job.next = now.addingTimeInterval(Weekly.week)
        persist(job)
        let exclusions = storage.excluded
        guard var current = plan else { return false }
        current.next = now
        let task = current
        storage.stage = .reviewing
        Task {
            let result = await Task.detached(priority:.utility) {
                task.run(exclusions,now:now,pluggedIn:true)
            }.value
            let summary = now.formatted(date:.abbreviated,time:.omitted) + " · " +
                (result.count > 0 ? "\(result.count) moved to Trash (\(space(result.bytes)))." : "No files moved.") +
                (result.failed ? " A file changed. Maintenance paused. Check Trash." : result.held ? " Some items were unavailable." : "")
            if result.failed { stop() }
            report = summary
            prefs.set(summary,forKey:"weekly.report")
            storage.stage = .idle
            storage.refresh()
        }
        return true
    }
}

struct MaintenanceView: View {
    let model: Storage
    @State private var modules = false
    @State private var bottles = false
    @State private var days = 60
    @State private var preview: Weekly.Preview?
    @State private var asking = false
    @State private var generation = UUID()
    private var choice: Weekly { Weekly(modules:modules,bottles:bottles,days:days,next:.distantFuture) }
    private var store: WeeklyStore { model.upkeep }
    var body: some View {
        VStack(alignment:.leading,spacing:13) {
            if let rule = store.plan {
                Label("Next check from " + rule.next.formatted(date:.abbreviated,time:.omitted), systemImage:"calendar")
                    .fontWeight(.semibold)
                Text([rule.modules ? "Xcode modules" : nil, rule.bottles ? "Homebrew bottles" : nil].compactMap{$0}.joined(separator:" and ") + " unused for \(rule.days) days.")
            } else {
                Text("Move old caches to Trash weekly").font(.headline)
                Toggle("Xcode compiled modules",isOn:$modules).disabled(model.excluded.contains(.xcode))
                Toggle("Homebrew bottle downloads",isOn:$bottles).disabled(model.excluded.contains(.brew))
                Picker("Unused for",selection:$days) {
                    ForEach([30,60,90],id:\.self) { Text("\($0) days").tag($0) }
                }
                if let p = preview {
                    Text("Eligible now   \(p.count) files · \(space(p.bytes))" + (p.skipped > 0 ? "\nSome sources are busy or unavailable." : "")).font(.callout)
                } else if choice.valid { ProgressView("Checking eligibility…").controlSize(.small) }
            }
            Divider()
            Text("While the menu app runs on AC power, up to 100 matching files move to Trash each week. No folders, no automatic emptying. Use Finder to put files back.")
            Text("Command-line builds can go undetected. Leave this off if you rely on offline packages or unattended builds.").foregroundStyle(.secondary)
            if let report = store.report { Text(report).font(.callout).foregroundStyle(.secondary) }
            if store.plan != nil {
                Button("Turn off maintenance") { store.stop(); modules = false; bottles = false }.buttonStyle(ActionStyle())
            } else {
                Button("Enable weekly moves…") { asking = true }
                    .buttonStyle(ActionStyle()).disabled(!choice.valid || preview == nil || preview?.groups.isEmpty != false)
            }
        }
        .fixedSize(horizontal:false,vertical:true)
        .onChange(of:choice) { _,rule in
            generation = UUID()
            let lease = generation
            preview = nil
            guard rule.valid, store.plan == nil else { return }
            let exclusions = model.excluded
            Task {
                let found = await Task.detached(priority:.utility) { rule.inspect(exclusions) }.value
                if generation == lease { preview = found }
            }
        }
        .alert("Allow weekly moves to Trash?", isPresented:$asking) {
            Button("Cancel",role:.cancel) {}
            Button("Enable maintenance") { if choice.valid, preview != nil { store.schedule(choice) } }
        } message: {
            Text("Starting in seven days, Wiggle Room can move eligible files from the checked categories to Trash without asking again. Files must be unused for at least \(days) days. Turn this off in Settings at any time.")
        }
    }
}

import Foundation

struct Receipt: Codable, Sendable {
    enum Action: String, Codable, Sendable { case cache, trash, cloud }
    var action: Action
    var date = Date()
    var bytes: Int64 = 0
    var count = 0
    var skipped = 0
    var before: Int64?
    var after: Int64?
    var planner: Plan.Source = .local
    var suggestion: Kind?
    var parts: [String: Int64] = [:]
    var delta: Int64? {
        guard let before, let after else { return nil }
        return after - before
    }

    var title: String {
        if count == 0 { return "Nothing changed" }
        switch action {
        case .cache: return "Cleared \(space(bytes)) of caches"
        case .trash: return "Moved \(space(bytes)) to Trash"
        case .cloud: return "Requested \(space(bytes)) offload"
        }
    }
}

struct Cleaner: Sendable {
    let locations: Locations

    func clean(scan: Scan, plan: Plan, activity: () -> Activity = { .read() },
               progress: (Kind) -> Void = { _ in }) -> Receipt {
        var receipt = Receipt(action: .cache, planner: plan.source, suggestion: plan.suggestion)
        guard (0...180).contains(Date().timeIntervalSince(scan.checked)), scan.activityAvailable,
              Set(plan.order).count == plan.order.count else { return receipt }
        let approved = Set(Scanner(locations: locations).areas())
        let planned = scan.buckets.filter { $0.block == nil && plan.order.contains($0.area.kind) }
        receipt.skipped = planned.reduce(0) { $0 + $1.files.count }
        receipt.before = Capacity.read()?.free
        var live = activity()
        var lastCheck = Date()
        for kind in plan.order where !Task.isCancelled {
            progress(kind)
            for bucket in planned where bucket.area.kind == kind && approved.contains(bucket.area) {
                let area = bucket.area
                guard live.valid, !kind.active(live), !live.busy(area.root) else { continue }
                let cutoff = Int(Date().timeIntervalSince1970) - area.minHours * 3600
                for file in bucket.files {
                    if Task.isCancelled { break }
                    if Date().timeIntervalSince(lastCheck) > 1.5 {
                        live = activity()
                        lastCheck = Date()
                        if !live.valid || kind.active(live) || live.busy(area.root) { break }
                    }
                    guard file.stamp.modified <= cutoff, area.accepts(file.name, isFolder: false),
                          Files.removeCacheFile(file, under: area.root) else { continue }
                    receipt.bytes += file.stamp.allocated
                    receipt.parts[kind.rawValue, default: 0] += file.stamp.allocated
                    receipt.count += 1
                    receipt.skipped -= 1
                }
            }
        }
        receipt.date = Date()
        receipt.after = Capacity.read()?.free
        return receipt
    }

    func review(_ selection: [Suggestion]) -> Receipt {
        let cloud = selection.first?.reason == .cloud
        var receipt = Receipt(action: cloud ? .cloud : .trash)
        guard selection.allSatisfy({ ($0.reason == .cloud) == cloud }) else { return receipt }
        receipt.before = Capacity.read()?.free
        let result = Review(locations: locations).apply(selection)
        receipt.count = result.done
        receipt.bytes = result.bytes
        receipt.skipped = selection.count - result.done
        receipt.after = Capacity.read()?.free
        return receipt
    }
}

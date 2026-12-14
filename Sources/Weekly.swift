import Foundation

/// A schedule can only refer to these two existing cache exceptions. No caller
/// can supply a path, command, folder grant or unbounded file count.
struct Weekly: Sendable, Codable, Equatable {
    let modules: Bool
    let bottles: Bool
    let days: Int
    var next: Date
    static let week: TimeInterval = 7 * 86400
    static let limit = 100
    var valid: Bool { (modules || bottles) && [30,60,90].contains(days) && next.timeIntervalSince1970.isFinite }
    func due(_ date: Date, pluggedIn: Bool) -> Bool { valid && pluggedIn && next <= date }
    struct Batch: Sendable {
        let session: ArchiveReview
        let files: [Entry]
    }
    struct Preview: Sendable {
        var groups = [Batch]()
        var skipped = 0
        var count: Int { groups.reduce(0) { $0 + $1.files.count } }
        var bytes: Int64 { groups.flatMap(\.files).reduce(0) { $0 + $1.stamp.allocated } }
    }

    func inspect(_ limits: Set<Kind>, home: Locations = Locations(), now: Date = .now,
                 activity: Activity = .read()) -> Preview {
        var result = Preview()
        guard valid, activity.valid else { result.skipped = 1; return result }
        for kind in [Kind.xcode,.brew] {
            let category: ArchiveReview.Source = kind == .xcode ? .modules : .bottles
            guard (kind == .xcode ? modules : bottles), !limits.contains(kind) else { continue }
            let root = home.home + "/" + category.relative
            guard !activity.busy(root), category.available(activity),
                  let review = ArchiveReview(category,selection:root,days:days,locations:home) else {
                result.skipped += 1
                continue
            }
            let findings = review.find(activity:activity,now:now)
            guard findings.message == nil else { result.skipped += 1; continue }
            result.groups.append(Batch(session:review, files:Array(findings.items.prefix(Self.limit - result.count))))
        }
        return result
    }

    struct Result: Sendable {
        var count = 0
        var bytes: Int64 = 0
        var held = false
        var failed = false
    }

    func run(_ limits: Set<Kind>, home: Locations = Locations(), now: Date, pluggedIn: Bool,
             activity: () -> Activity = { .read() },
             trash: (URL) throws -> URL? = ArchiveReview.trash) -> Result {
        guard due(now, pluggedIn:pluggedIn) else { return Result(held:true) }
        let preview = inspect(limits,home:home,now:now,activity:activity())
        var result = Result(held:preview.skipped > 0)
        for group in preview.groups where !group.files.isEmpty && !Task.isCancelled {
            let live = activity()
            guard live.valid, !live.busy(group.session.root) else { result.held = true; continue }
            let moved = group.session.move(group.files, activity: activity, now: { now }, trash:trash)
            result.count += moved.count
            result.bytes += moved.bytes
            if moved.count != group.files.count { result.held = true }
            if moved.mismatch { result.failed = true; break }
        }
        return result
    }
}

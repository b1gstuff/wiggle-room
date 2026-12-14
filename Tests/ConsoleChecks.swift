import Foundation
import Darwin

func runConsoleChecks() throws {
    let now = Date()
    let gb: Int64 = 1_000_000_000
    let secret = "PRIVATEVALUE"
    var history = Trend()
    for offset in 0...7 {
        let day = Calendar.current.date(byAdding: .day, value: offset - 7, to: now)!
        history.record(date: day, free: (55 - Int64(offset)) * gb, total: 100 * gb,
                       categories: ["npm": Int64(offset), secret: 5])
    }

    func bucket(_ kind: Kind, _ bytes: Int64, held: Bool = false) -> Bucket {
        var metadata = stat()
        metadata.st_mode = S_IFREG
        metadata.st_uid = getuid()
        metadata.st_nlink = 1
        metadata.st_blocks = bytes / 512
        let file = Entry(path: "/" + secret, stamp: Stamp(metadata, device: metadata.st_dev)!)
        return Bucket(area: Area(kind: kind, root: secret, minHours: 0), files: [file],
                      block: held ? secret : nil)
    }
    let sample = Scan(buckets: [bucket(.brew, 3 * gb), bucket(.npm, 2 * gb),
                                bucket(.slack, gb, held: true), bucket(.pip, gb)])
    var scans = 0
    var inputs = Console.Inputs(now: now, capacity: { Capacity(free: 48 * gb, total: 100 * gb) },
                                important: { 52_000_000_000 }, swap: { nil }, goal: { 50 },
                                excluded: { [.pip] }, trend: { history },
                                scan: { scans += 1; return sample })

    func output(_ args: [String], code: Int32 = 0) throws -> [String: Any] {
        guard let result = Console.run(args, inputs: inputs) else { preconditionFailure("Missing CLI output") }
        precondition(result.code == code)
        let raw = String(decoding: result.data, as: UTF8.self)
        precondition(!raw.contains(secret) && !raw.contains("\n"))
        let json = try JSONSerialization.jsonObject(with: result.data) as! [String: Any]
        precondition(json["readOnly"] as? Bool == true && json["ok"] as? Bool == (code == 0))
        return json
    }
    precondition(Console.run([], inputs: inputs) == nil)
    precondition(Console.run(["-psn_0_1"], inputs: inputs) == nil)
    precondition(Console.run(["-NSDocumentRevisionsDebugMode", "YES"], inputs: inputs) == nil)
    for bad in [["cleanup", "--yes"], ["purge", secret], ["trash"], ["reclaim"], ["undo"],
                ["--json"], ["status", "--json", "--json"], ["scan", "--path", secret],
                ["changes", "--days", "0"], ["changes", "--days", "121"], ["--delete"]] {
        _ = try output(bad, code: 2)
    }
    let caps = try output(["--json", "capabilities"])
    precondition((caps["commands"] as? [String])?.count == 7)
    let status = try output(["status"])
    precondition(status["daysUntilFull"] as? Int == 48 && status["daysUntilTarget"] as? Int == 0)
    let changes = try output(["changes", "--days", "5", "--json"])
    let rows = changes["categories"] as! [[String: Any]]
    precondition(rows.count == 1 && rows.first?["changeBytes"] as? Int == 5)
    let system = try output(["system"])
    precondition(system["swapUsedBytes"] is NSNull && system["importantCapacityBytes"] as? Int64 == 52 * gb)
    inputs.trend = { Trend() }
    let empty = try output(["changes"])
    precondition(empty["from"] is NSNull && empty["to"] is NSNull)
    let initial = try output(["status"])
    precondition(initial["daysUntilFull"] is NSNull && scans == 0)
    let plan = try output(["plan"])
    precondition(plan["estimatedBytes"] as? Int64 == 2 * gb && plan["remainingShortfallBytes"] as? Int64 == 0)
    for verb in ["scan", "cleanup"] {
        let result = try output([verb])
        let categories = result["categories"] as! [[String: Any]]
        precondition(categories.count == 4 && result["estimatedBytes"] as? Int64 == 5 * gb)
        precondition(categories.filter { $0["selected"] as? Bool == true }.count == 2)
    }
    inputs.capacity = { nil }
    _ = try output(["scan"], code: 1)
    precondition(scans == 3)
    print("Read-only console and redaction checks passed")
}

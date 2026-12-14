import Foundation

/// Read-only snapshots. Never send file names, scan diagnostics, CLI arguments
/// or unrecognized preference keys to stdout, including in error responses.
enum Console {
    private enum Command: String, CaseIterable {
        case status, changes, cleanup, scan, capabilities, system, plan
    }

    // Lazy inputs keep status and history queries independent of the scanner.
    struct Inputs {
        var now = Date.now
        var capacity: () -> Capacity? = { Capacity.read() }
        var important = StorageFacts.importantCapacity
        var swap = StorageFacts.swapUsed
        var goal: () -> Int = { UserDefaults.standard.object(forKey: "goalGB") as? Int ?? 50 }
        var excluded: () -> Set<Kind> = {
            Set((UserDefaults.standard.stringArray(forKey: "excluded") ?? []).compactMap(Kind.init(rawValue:)))
        }
        var trend: () -> Trend = {
            guard let data = UserDefaults.standard.data(forKey: "trend.v1"),
                  let history = try? JSONDecoder().decode(Trend.self, from: data) else { return Trend() }
            return history
        }
        var scan: () -> Scan = { Scanner(locations: Locations()).scan() }
    }

    static func dispatch(_ args: [String]) -> Int32? {
        guard let response = run(args, inputs: Inputs()) else { return nil }
        print(String(decoding: response.data, as: UTF8.self))
        return response.code
    }

    static func run(_ args: [String], inputs: Inputs) -> (code: Int32, data: Data)? {
        guard let first = args.first else { return nil }
        if ["-psn_", "-NS", "-Apple", "-com.apple."].contains(where: first.hasPrefix) { return nil }
        var fields: [String: Any] = ["schema": 1, "readOnly": true]
        func reply(_ code: Int32 = 0, _ error: String? = nil) -> (Int32, Data) {
            fields["ok"] = code == 0
            fields["error"] = error
            guard let data = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]) else {
                return (1, Data(#"{"ok":false,"error":"encoding failed"}"#.utf8))
            }
            return (code, data)
        }
        var tokens = args
        if let index = tokens.firstIndex(of: "--json") { tokens.remove(at: index) }
        guard let verb = tokens.first,
              let command = Command(rawValue: ["--help", "-h"].contains(verb) ? "capabilities" : verb)
        else { return reply(2, "Unsupported command. Use capabilities to list read-only commands.") }
        var days = 7
        if tokens.count != 1 {
            guard command == .changes, tokens.count == 3, tokens[1] == "--days",
                  tokens[2].utf8.allSatisfy({ (48...57).contains($0) }),
                  let count = Int(tokens[2]), (1...Trend.historyDays).contains(count) else {
                return reply(2, "Invalid options. Use --json or changes --days 1…120.")
            }
            days = count
        }
        fields["command"] = command.rawValue
        switch command {
        case .capabilities:
            fields["commands"] = Command.allCases.map(\.rawValue)
            fields["maxDays"] = Trend.historyDays
            fields["defaultDays"] = 7
            fields["format"] = "json"
            return reply()
        case .changes:
            let history = inputs.trend()
            let pair = history.comparison(days: days)
            let differences = history.changes(days: days)
            fields["days"] = days
            fields["from"] = pair?.from.date.ISO8601Format() as Any
            fields["to"] = pair?.to.date.ISO8601Format() as Any
            fields["categories"] = Kind.allCases.compactMap { kind -> [String: Any]? in
                guard let delta = differences[kind.rawValue] else { return nil }
                return ["category": kind.title, "changeBytes": delta]
            }
            return reply()
        default: break
        }
        guard let disk = inputs.capacity(), disk.total > 0, (0...disk.total).contains(disk.free)
        else { return reply(1, "Volume capacity unavailable.") }
        let target = StorageFacts.target(inputs.goal(), total: disk.total)
        let shortfall = max(0, target - disk.free)
        fields["freeBytes"] = disk.free
        fields["totalBytes"] = disk.total
        fields["targetBytes"] = target
        fields["shortfallBytes"] = shortfall
        if command == .system {
            fields["importantCapacityBytes"] = inputs.important() as Any
            fields["swapUsedBytes"] = inputs.swap() as Any
        } else if command == .status {
            var history = inputs.trend()
            // Refresh the calculation in memory. The GUI owns persisted history.
            history.record(date: inputs.now, free: disk.free, total: disk.total)
            fields["sampleDays"] = history.recent(days: 14).count
            fields["dailyUseBytes"] = history.dailyUse as Any
            fields["daysUntilFull"] = history.daysUntil() as Any
            fields["daysUntilTarget"] = history.daysUntil(target: target) as Any
            fields["percentFree"] = StorageFacts.percent(disk)
            fields["lowSpace"] = StorageFacts.alertLevel(disk, trend: history, target: target) == 3
        } else {
            let scan = inputs.scan()
            let blocked = scan.lines(blocked: true)
            let excluded = inputs.excluded()
            let ready = scan.lines(blocked: false)
            let enabled = ready.filter { !excluded.contains($0.kind) }
            let selected = command == .plan ? StorageFacts.pick(enabled, shortfall: shortfall) : Set(enabled.map(\.kind))
            let bytes = enabled.filter { selected.contains($0.kind) }.reduce(Int64.zero) { $0 + $1.bytes }
            fields["activityAvailable"] = scan.activityAvailable
            fields["incomplete"] = scan.incomplete
            fields["scope"] = "Supported caches only"
            fields["estimatedBytes"] = bytes
            fields["remainingShortfallBytes"] = max(0, shortfall - bytes)
            fields["categories"] = (ready + blocked).map { row -> [String: Any] in
                let busy = row.reason != nil
                return ["category": row.kind.title, "bytes": row.bytes, "count": row.count,
                        "status": busy ? "held" : (excluded.contains(row.kind) ? "excluded" : "ready"),
                        "selected": !busy && selected.contains(row.kind), "impact": row.kind.impact]
            }
        }
        return reply()
    }
}

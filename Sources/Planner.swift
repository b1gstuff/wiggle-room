import Foundation

/// Only short, fixed labels and size bands cross this boundary. Paths, names,
/// access requests, shell commands and arbitrary prose have no representation.
struct Plan: Sendable {
    enum Source: String, Sendable, Codable { case local, codex, fallback }
    let order: [Kind]
    var suggestion: Kind?
    var source: Source

    struct Request: Sendable {
        let ready: [Line]
        let busy: [Line]
        let free: Int64

        var local: Plan { Plan(order: ready.map(\.kind), suggestion: busy.first?.kind, source: .local) }
        static func group(_ kind: Kind) -> String {
            switch kind {
            case .xcode: "build"
            case .pip, .brew, .npm, .yarn: "packages"
            case .spotify: "stream"
            default: "web"
            }
        }
        static func band(_ size: Int64) -> String {
            switch size {
            case ..<10_000_000: "under10MB"
            case ..<100_000_000: "10-100MB"
            case ..<500_000_000: "100-500MB"
            case ..<1_000_000_000: "0.5-1GB"
            case ..<5_000_000_000: "1-5GB"
            case ..<15_000_000_000: "5-15GB"
            default: "over15GB"
            }
        }
        var wire: Ranking {
            Ranking(ready: ready.map { Ranking.Record(group: Self.group($0.kind), band: Self.band($0.bytes)) },
                    busy: busy.map { Ranking.Record(group: Self.group($0.kind), band: Self.band($0.bytes)) },
                    free: Self.band(free))
        }
        var prompt: String { wire.prompt }
        func decode(_ data: Data) -> Plan? {
            guard data.count <= 4096,
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  Set(object.keys) == ["order","next"], let keys = object["order"] as? [String],
                  let next = object["next"] as? String else { return nil }
            let valid = Dictionary(uniqueKeysWithValues: ready.enumerated().map { ("A" + String($0.offset), $0.element.kind) })
            let suggestions = Dictionary(uniqueKeysWithValues: busy.enumerated().map { ("B" + String($0.offset), $0.element.kind) })
            guard Set(keys) == Set(valid.keys), keys.count == valid.count,
                  next == "none" || suggestions[next] != nil else { return nil }
            return Plan(order: keys.compactMap { valid[$0] }, suggestion: suggestions[next], source: .codex)
        }
    }
}

enum CodexPlanner {
    static func resolve(_ request: Plan.Request, enabled: Bool) -> Plan {
        guard enabled else { return request.local }
        var fallback = request.local
        fallback.source = .fallback
        guard request.wire.valid, let payload = try? JSONEncoder().encode(request.wire),
              let link = Link() else { return fallback }
        return request.decode(link.send("rank", payload, timeout: 26)) ?? fallback
    }
}

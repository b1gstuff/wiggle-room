import Foundation
import Security

@objc protocol RankingService {
    func perform(_ action: String, data: Data, reply: @escaping (Data) -> Void)
}

// The receiving service reconstructs every prompt. It does not accept a prompt,
// file path, environment, CLI flag, shell command or model name from the UI.
struct Ranking: Codable, Sendable {
    struct Record: Codable, Sendable {
        let group: String
        let band: String
    }
    let ready: [Record]
    let busy: [Record]
    let free: String
    var valid: Bool {
        let sizes = ["under10MB","10-100MB","100-500MB","0.5-1GB","1-5GB","5-15GB","over15GB"]
        return !ready.isEmpty && ready.count + busy.count <= 20 && sizes.contains(free)
            && (ready + busy).allSatisfy {
                ["web","build","packages","stream"].contains($0.group) && sizes.contains($0.band)
            }
    }
    func lines(_ records: [Record], _ prefix: String) -> String {
        records.enumerated().map { i, record in
            prefix + String(i) + " " + record.group + " " + record.band
        }.joined(separator: "\n")
    }
    var prompt: String {
        """
        Order approved rebuildable caches. Return only JSON with keys "order" and "next".
        Include every A ID exactly once in the order array. Favor large gains and low rebuild cost.
        Next is one B ID to suggest for later review, or "none". Never put a B ID in order.
        Never call tools. Free space band: \(free)
        Ready:
        \(lines(ready, "A"))
        Busy:
        \(lines(busy, "B"))
        """
    }

    static let deviceLink = "https://auth.openai.com/codex/device"
    static func code(_ text: String) -> String? {
        let plain = text.replacingOccurrences(of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression)
        guard plain.contains(deviceLink) else { return nil }
        return plain.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.range(of: "^[A-Z0-9]{3,6}-[A-Z0-9]{3,6}$", options: .regularExpression) != nil }
    }
}

// Pin each end to the signed code on disk in this bundle, even for an ad hoc local build.
enum Peer {
    static let name = "local.wiggleroom.StorageMenu.Planner"
    static func requirement(_ url: URL, id: String) -> String? {
        let flags = SecCSFlags(rawValue: 0)
        var code: SecStaticCode?, info: CFDictionary?
        guard SecStaticCodeCreateWithPath(url as CFURL, flags, &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let details = info as? [String:Any], details[kSecCodeInfoIdentifier as String] as? String == id,
              let hash = details[kSecCodeInfoUnique as String] as? Data, hash.count == 20 else { return nil }
        return "cdhash H\"" + hash.map { String(format: "%02x", $0) }.joined() + "\""
    }
}

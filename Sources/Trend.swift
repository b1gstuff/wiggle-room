import Foundation

/// One local calendar day per point. A capacity check never clears the last
/// category measurements taken on the same day.
struct Trend: Codable, Sendable, Equatable {
    struct Sample: Codable, Sendable, Equatable, Identifiable {
        let date: Date
        let free: Int64
        let total: Int64
        let categories: [String: Int64]
        var id: Date { date }
    }

    private(set) var samples: [Sample] = []
    static let historyDays = 120
    static let minimumDays = 5

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let saved = try values.decode([Sample].self, forKey: .samples)
        for sample in saved.suffix(Self.historyDays) {
            record(date: sample.date, free: sample.free, total: sample.total, categories: sample.categories)
        }
    }

    mutating func record(date: Date = .now, free: Int64, total: Int64, categories: [String: Int64]? = nil) {
        guard total > 0, (0...total).contains(free),
              date > .distantPast, date < .distantFuture else { return }
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: date)
        guard let cutoff = calendar.date(byAdding: .day, value: 1 - Self.historyDays, to: day) else { return }

        // A resized or replaced volume has a different baseline. On a clock
        // rollback, retain only the observations that still lie in the past.
        if samples.last?.total != total { samples.removeAll() }
        samples.removeAll { $0.date < cutoff || $0.date > day }
        let previous = samples.last?.date == day ? samples.popLast() : nil
        let counts = categories.map { values in
            values.filter { key, bytes in
                bytes >= 0 && !key.isEmpty && key.utf8.count <= 64 &&
                key.utf8.allSatisfy { (97...122).contains($0) || (65...90).contains($0) ||
                    (48...57).contains($0) || $0 == 95 || $0 == 45 }
            }
        } ?? previous?.categories ?? [:]
        samples.append(Sample(date: day, free: free, total: total, categories: counts))
    }

    /// A window of calendar days ending at the last point. No gaps are filled.
    func recent(days: Int) -> [Sample] {
        guard days > 0, let end = samples.last?.date,
              let start = Calendar.current.date(byAdding: .day, value: 1 - min(days, Self.historyDays), to: end)
        else { return [] }
        return samples.filter { $0.date >= start }
    }

    /// Signed bytes consumed per day. Use the median of consecutive observed
    /// slopes so one large install or cleanup cannot set the ongoing pace.
    var dailyUse: Int64? {
        let points = recent(days: 14)
        guard points.count >= Self.minimumDays else { return nil }
        let calendar = Calendar.current
        var slopes = [Double]()
        for (start, end) in zip(points, points.dropFirst()) {
            guard let days = calendar.dateComponents([.day], from: start.date, to: end.date).day,
                  days > 0 else { continue }
            slopes.append(Double(start.free - end.free) / Double(days))
        }
        guard slopes.count >= Self.minimumDays - 1 else { return nil }
        slopes.sort()
        let middle = (slopes[slopes.count / 2] + slopes[(slopes.count - 1) / 2]) / 2
        return Int64(exactly: middle.rounded())
    }

    /// A projection past one year would suggest more precision than we have.
    func daysUntil(target: Int64 = 0) -> Int? {
        guard target >= 0, let latest = samples.last else { return nil }
        if latest.free <= target { return 0 }
        guard let pace = dailyUse, pace > 0 else { return nil }
        let remaining = latest.free - target
        let days = remaining / pace + (remaining % pace == 0 ? 0 : 1)
        return days <= 365 ? Int(days) : nil
    }

    /// The widest available comparison within the requested elapsed days.
    func comparison(days: Int) -> (from: Sample, to: Sample)? {
        guard days > 0 else { return nil }
        let scans = recent(days: min(days, Self.historyDays) + 1).filter { !$0.categories.isEmpty }
        guard let from = scans.first, let to = scans.last, from.date < to.date else { return nil }
        return (from, to)
    }

    /// Missing categories have unknown size, so compare only matching IDs.
    func changes(days: Int) -> [String: Int64] {
        guard let pair = comparison(days: days) else { return [:] }
        var result: [String: Int64] = [:]
        for (key, bytes) in pair.to.categories {
            if let old = pair.from.categories[key] { result[key] = bytes - old }
        }
        return result
    }
}

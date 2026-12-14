import Foundation

func runTrendChecks() {
    let calendar = Calendar.current
    // Include a daylight-saving transition in common European time zones.
    let start = calendar.date(from: DateComponents(year: 2026, month: 3, day: 24, hour: 12))!
    func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: start)!
    }

    var history = Trend()
    precondition(history.dailyUse == nil && history.daysUntil() == nil)
    history.record(date: day(0), free: 201, total: 200)
    history.record(date: day(0), free: -1, total: 200)
    history.record(date: day(0), free: 0, total: 0)
    precondition(history.samples.isEmpty)
    history.record(date: day(0), free: 100, total: 200,
                   categories: ["npm": 5, "old": 2, "/private/path": 1, "negative": -3])
    history.record(date: day(0).addingTimeInterval(60), free: 99, total: 200)
    precondition(history.samples.count == 1 && history.samples.first?.free == 99)
    precondition(history.samples.first?.categories == ["npm": 5, "old": 2])
    precondition(history.daysUntil(target: 100) == 0 && history.daysUntil(target: -1) == nil)
    precondition(history.changes(days: 7).isEmpty)

    for i in [2, 4, 5] {
        history.record(date: day(i), free: 99 - Int64(i * 3), total: 200)
    }
    precondition(history.dailyUse == nil)
    history.record(date: day(7), free: 78, total: 200, categories: ["npm": 9, "new": 11])
    precondition(history.recent(days: 8).count == 5 && history.recent(days: 7).count == 4)
    precondition(history.recent(days: 0).isEmpty && history.dailyUse == 3)
    precondition(history.daysUntil() == 26 && history.daysUntil(target: 68) == 4)
    precondition(history.changes(days: 7) == ["npm": 4] && history.changes(days: 6).isEmpty)
    history.record(date: day(7), free: 78, total: 200, categories: ["npm": 1])
    precondition(history.changes(days: 7) == ["npm": -4])
    guard let saved = try? JSONEncoder().encode(history),
          let restored = try? JSONDecoder().decode(Trend.self, from: saved) else {
        preconditionFailure("Storage history round trip")
    }
    precondition(history == restored)

    var steady = Trend(), growing = Trend(), recovery = Trend(), slow = Trend()
    for i in 0...8 {
        steady.record(date: day(i), free: i < 4 ? 100 : 55, total: 200)
        growing.record(date: day(i), free: i == 4 ? 7 : 100 - Int64(i * 2), total: 200)
        recovery.record(date: day(i), free: Int64(i * 2), total: 200)
        slow.record(date: day(i), free: 10_000 - Int64(i), total: 10_000)
    }
    precondition(steady.dailyUse == 0 && steady.daysUntil() == nil)
    precondition(growing.dailyUse == 2 && growing.daysUntil() == 42)
    precondition(recovery.dailyUse == -2 && recovery.daysUntil() == nil)
    precondition(slow.dailyUse == 1 && slow.daysUntil() == nil)
    history.record(date: day(30), free: 60, total: 200)
    precondition(history.dailyUse == nil)
    history.record(date: day(3), free: 87, total: 200)
    precondition(history.samples.count == 3 && history.samples.last?.free == 87)
    history.record(date: day(3), free: 87, total: 300)
    precondition(history.samples.count == 1)
    for i in 4...140 { history.record(date: day(i), free: 87, total: 300) }
    precondition(history.samples.count == 120 && history.samples.first?.date == calendar.startOfDay(for: day(21)))
    history.record(date: day(260), free: 0, total: 300)
    precondition(history.samples.count == 1 && history.daysUntil() == 0)
    print("Storage history and forecast checks passed")
}

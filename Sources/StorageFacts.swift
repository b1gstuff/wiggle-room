import Foundation
import Darwin

struct StorageFacts {
    static let unit: Int64 = 1_000_000_000

    static func importantCapacity() -> Int64? {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        guard let value = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage, value >= 0 else { return nil }
        return value
    }

    static func swapUsed() -> Int64? {
        var info = xsw_usage()
        var size = MemoryLayout.size(ofValue: info)
        guard sysctlbyname("vm.swapusage", &info, &size, nil, 0) == 0,
              size == MemoryLayout.size(ofValue: info) else { return nil }
        return Int64(exactly: info.xsu_used)
    }

    static func target(_ gb: Int, total: Int64) -> Int64 {
        min(max(0, total), Int64(min(2000, max(1, gb))) * unit)
    }

    // Minimize overshoot, then the number of groups. Only the caller's enabled
    // and idle categories are eligible. No file or command is returned.
    static func pick(_ rows: [Line], shortfall: Int64) -> Set<Kind> {
        guard shortfall > 0 else { return [] }
        let eligible = rows.filter { $0.reason == nil && $0.bytes > 0 }
            .sorted { $0.kind.rawValue < $1.kind.rawValue }
        guard !eligible.isEmpty, eligible.count <= 16,
              Set(eligible.map(\.kind)).count == eligible.count else { return [] }
        var best = Set(eligible.map(\.kind))
        var bytes = Int64.max
        for mask in 1..<(1 << eligible.count) {
            var sum: Int64 = 0
            for (i,line) in eligible.enumerated() where mask & (1 << i) != 0 {
                let (next, overflow) = sum.addingReportingOverflow(line.bytes)
                sum = overflow ? .max : next
            }
            guard sum >= shortfall && (sum < bytes || (sum == bytes && mask.nonzeroBitCount < best.count)) else { continue }
            bytes = sum
            best = Set(eligible.enumerated().compactMap { mask & (1 << $0.offset) != 0 ? $0.element.kind : nil })
        }
        return best
    }

    static func percent(_ cap: Capacity) -> Int {
        guard cap.total > 0 else { return 0 }
        return Int((100 * Double(max(0, min(cap.total, cap.free))) / Double(cap.total)).rounded(.down))
    }

    static func alertLevel(_ cap: Capacity, trend: Trend, target: Int64) -> Int {
        guard cap.total > 0 else { return 0 }
        if cap.free < min(20 * unit, cap.total / 10) { return 3 }
        if cap.free < target { return 2 }
        if let days = trend.daysUntil(target: target), (1...7).contains(days) { return 1 }
        return 0
    }
}

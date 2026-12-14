import SwiftUI
import UserNotifications
import AppKit

@MainActor @Observable
final class Insight {
    let prefs: UserDefaults
    var trend = Trend()
    var goal: Int { didSet { prefs.set(goal, forKey: "goalGB") } }
    var recordHistory: Bool { didSet {
        prefs.set(recordHistory, forKey: "recordHistory")
        if !recordHistory { erase() }
    } }
    var barPercent: Bool { didSet { prefs.set(barPercent, forKey: "barPercent") } }
    var warnings: Bool { didSet { prefs.set(warnings, forKey: "warnings") } }
    var weekly: Bool { didSet { prefs.set(weekly, forKey: "weekly") } }
    var paused: Date? { didSet { prefs.set(paused, forKey: "pausedAlerts") } }
    var notificationError: String?
    var deciding = false
    private var recorded: Date?
    private var delivering = false
    private var checked: Date?
    private var lastReminder: Date? {
        get { prefs.object(forKey: "lastReminder") as? Date }
        set { prefs.set(newValue, forKey: "lastReminder") }
    }

    init(_ prefs: UserDefaults) {
        self.prefs = prefs
        goal = min(2000, max(1, prefs.object(forKey: "goalGB") as? Int ?? 50))
        recordHistory = prefs.object(forKey: "recordHistory") as? Bool ?? true
        barPercent = prefs.bool(forKey: "barPercent")
        warnings = prefs.bool(forKey: "warnings")
        weekly = prefs.bool(forKey: "weekly")
        paused = prefs.object(forKey: "pausedAlerts") as? Date
        if let data = prefs.data(forKey: "trend.v1"), let saved = try? JSONDecoder().decode(Trend.self, from: data), recordHistory {
            trend = saved
        } else { trend = Trend() }
    }

    func erase() {
        trend = Trend()
        recorded = nil
        for key in ["trend.v1", "folderLens.v1"] { prefs.removeObject(forKey: key) }
    }

    func observe(_ cap: Capacity?, rows: [Line]? = nil, force: Bool = false) {
        guard let cap else { return }
        let now = Date()
        if recordHistory && (force || rows != nil || recorded.map {
            !Calendar.current.isDateInToday($0) || now.timeIntervalSince($0) >= 1800 || $0 > now
        } ?? true) {
            var groups: [String:Int64]?
            if let rows {
                var totals = Dictionary(uniqueKeysWithValues: Kind.allCases.map { ($0.rawValue, Int64(0)) })
                for row in rows { totals[row.kind.rawValue, default: 0] += row.bytes }
                groups = totals
            }
            trend.record(date: now, free: cap.free, total: cap.total, categories: groups)
            if let data = try? JSONEncoder().encode(trend) { prefs.set(data, forKey:"trend.v1") }
            recorded = now
        }
        guard !delivering, warnings, (paused ?? .distantPast) <= now else { return }
        let level = StorageFacts.alertLevel(cap, trend: trend, target: target(cap))
        guard level > 0 else { return }
        let last = prefs.object(forKey:"warnedAt") as? Date ?? .distantPast
        guard now.timeIntervalSince(last) >= 86400 || level > prefs.integer(forKey:"warnedLevel") else { return }
        let title = level == 3 ? "Low disk space" : level == 2 ? "Below your free space goal" : "Approaching your free space goal"
        let message = "\(space(cap.free)) free. Review your cleanup plan in Wiggle Room."
        issue(title: title, text: message, level: level)
    }

    func target(_ cap: Capacity) -> Int64 { StorageFacts.target(goal, total: cap.total) }

    func configure(_ isWeekly: Bool, enabled: Bool) {
        let key = isWeekly ? "review" : "space"
        notificationError = nil
        if !enabled {
            if isWeekly { weekly = false } else { warnings = false }
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [key])
            return
        }
        guard !deciding else { return }
        deciding = true
        Task {
            defer { deciding = false }
            do {
                guard try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) else {
                    notificationError = "Allow notifications for Wiggle Room in System Settings."
                    return
                }
                if isWeekly {
                    lastReminder = .now
                    weekly = true
                } else { warnings = true }
            } catch { notificationError = "macOS couldn’t enable notifications for this build." }
        }
    }

    func issue(title: String, text: String, level: Int) {
        delivering = true
        let now = Date()
        let id = level == 0 ? "review" : "space"
        Task {
            defer { delivering = false }
            guard (level == 0 ? weekly : warnings), (paused ?? .distantPast) <= now else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = text
            do {
                try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
            } catch {
                notificationError = "Couldn’t send a reminder. Check Notifications in System Settings."
            }
            if level == 0 { lastReminder = now }
            else {
                prefs.set(now, forKey:"warnedAt")
                prefs.set(level, forKey:"warnedLevel")
            }
        }
    }

    func pollReview() {
        let now = Date()
        guard weekly, (paused ?? .distantPast) < now, !delivering,
              now.timeIntervalSince(lastReminder ?? now) >= 7 * 86400,
              now.timeIntervalSince(checked ?? .distantPast) >= 86400 else { return }
        checked = now
        Task {
            let result = await Storage.runScan(Locations())
            guard weekly, !delivering, result.activityAvailable, !result.incomplete else { return }
            let enabled = Set(prefs.stringArray(forKey: "excluded") ?? [])
            let rows = result.lines(blocked: false)
            let total = rows.filter { !enabled.contains($0.kind.rawValue) }.reduce(Int64.zero) { $0 + $1.bytes }
            guard total >= StorageFacts.unit else { lastReminder = now; return }
            issue(title: "Your weekly storage review", text: "\(space(total)) of selected caches could be cleared. Open Wiggle Room to review.", level: 0)
        }
    }
}

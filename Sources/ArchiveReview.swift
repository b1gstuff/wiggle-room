import Foundation
import Darwin

/// Review one location. User-picked paths are never used by maintenance.
/// No path is retained in history or sent to the planner.
struct ArchiveReview: Sendable {
    enum Source: String, CaseIterable, Identifiable, Sendable {
        case xcode = "Xcode intermediates"
        case logs = "Logs and crash reports"
        case gradle = "Gradle downloads"
        case code = "VS Code downloads"
        case cursor = "Cursor downloads"
        case bottles = "Homebrew bottles"
        case modules = "Xcode modules"

        var id: String { rawValue }
        var relative: String {
            switch self {
            case .modules: "Library/Developer/Xcode/DerivedData/ModuleCache.noindex"
            case .bottles: "Library/Caches/Homebrew/downloads"
            case .logs: "Library/Logs"
            case .xcode: "Library/Developer/Xcode/DerivedData"
            case .gradle: ".gradle/caches/modules-2/files-2.1"
            case .code: "Library/Application Support/Code/CachedExtensionVSIXs"
            case .cursor: "Library/Application Support/Cursor/CachedExtensionVSIXs"
            }
        }
        var impact: String {
            switch self {
            case .bottles: "Homebrew may need to download these again."
            case .modules: "Xcode may need to recompile these modules."
            case .logs: "Keep logs you might need for support."
            case .xcode: "Finish builds first. Xcode may rebuild these files."
            case .gradle: "Finish builds first. Some packages may no longer be online."
            case .code, .cursor: "Only cached extension installers are listed. Keep any you need offline."
            }
        }
        func available(_ activity: Activity) -> Bool {
            guard activity.valid else { return false }
            switch self {
            case .xcode, .modules: return !Kind.xcode.active(activity)
            case .bottles: return !Kind.brew.active(activity)
            case .code, .cursor:
                let names = self == .code ? ["code", "visual studio code", "com.microsoft.vscode"] : ["cursor", "com.todesktop.230313mzl4w4u92"]
                return !activity.commands.contains { command in
                    names.contains { command == $0 || command.hasPrefix($0 + " ") }
                }
            case .gradle:
                return !activity.commands.contains { name in
                    ["gradle", "java", "android studio", "intellij idea"].contains { name.hasPrefix($0) }
                }
            case .logs: return true
            }
        }

        // Restrict traversal before entering a subdirectory. A project under
        // DerivedData is never scanned outside its compiler intermediates.
        func permits(_ parts: [String], directory: Bool) -> Bool {
            guard let name = parts.last, !parts.isEmpty,
                  parts.allSatisfy({ part in
                      !part.isEmpty && !part.hasPrefix(".") &&
                      !part.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) || CharacterSet.illegalCharacters.contains($0) }
                  }) else { return false }
            switch self {
            case .bottles:
                return !directory && parts.count == 1 && name.utf8.count > 85 &&
                    name.prefix(64).allSatisfy(\.isHexDigit) && name.dropFirst(64).hasPrefix("--") &&
                    name.hasSuffix(".bottle.tar.gz")
            case .modules:
                guard let folder = parts.first, (6...36).contains(folder.utf8.count),
                      folder.utf8.allSatisfy({ (65...90).contains($0) || (48...57).contains($0) }) else { return false }
                if directory { return parts.count == 1 }
                guard parts.count == 2, name.hasSuffix(".pcm"), let dash = name.lastIndex(of:"-") else { return false }
                let digest = name[name.index(after:dash)...].dropLast(4)
                return (6...36).contains(digest.utf8.count) &&
                    digest.utf8.allSatisfy { (65...90).contains($0) || (48...57).contains($0) }
            case .xcode:
                guard parts.count <= 16, let folder = parts.first,
                      let dash = folder.lastIndex(of: "-"), dash > folder.startIndex else { return false }
                let suffix = folder[folder.index(after: dash)...]
                guard suffix.utf8.count == 28, suffix.utf8.allSatisfy({ (97...122).contains($0) }),
                      parts.count < 2 || parts[1] == "Build",
                      parts.count < 3 || parts[2] == "Intermediates.noindex" else { return false }
                if directory {
                    return !["git","xcarchive","xcodeproj","xcworkspace","app","framework","bundle"].contains((name as NSString).pathExtension.lowercased())
                }
                return parts.count > 3 && ["o","pcm","pch","dia","swiftdeps","bc"].contains((name as NSString).pathExtension)
            case .logs:
                if directory { return parts.count <= 4 && !name.hasSuffix(".app") && !name.hasSuffix(".bundle") }
                if parts.first == "DiagnosticReports" {
                    return name.hasSuffix(".ips") || name.hasSuffix(".crash")
                }
                let base = name.hasSuffix(".gz") ? String(name.dropLast(3)) : name
                let ext = (base as NSString).pathExtension
                let rotated = !ext.isEmpty && ext.utf8.count <= 4 && ext.utf8.allSatisfy { (48...57).contains($0) }
                return base.hasSuffix(".log") || (rotated && (base as NSString).deletingPathExtension.hasSuffix(".log"))
            case .gradle:
                guard parts.count <= 5, parts.count < 4 ||
                        (parts[3].utf8.count == 40 && parts[3].utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })) else { return false }
                if directory { return parts.count < 5 }
                return parts.count == 5 && name.hasPrefix(parts[1] + "-" + parts[2]) &&
                    ["jar", "aar", "klib"].contains((name as NSString).pathExtension)
            case .code, .cursor:
                // VS Code can omit the .vsix extension in its package cache.
                guard !directory, parts.count == 1 else { return false }
                let key = name.hasSuffix(".vsix") ? String(name.dropLast(5)) : name
                return key.wholeMatch(of: /[A-Za-z0-9_-]+\.[A-Za-z0-9_.-]+-[0-9]+\.[0-9]+\.[0-9]+([+-][A-Za-z0-9.-]+)?/) != nil
            }
        }
    }

    struct DirectoryID: Sendable, Equatable {
        private let device: dev_t
        private let inode: ino_t
        init?(_ fd: Int32, device: dev_t) {
            var s = stat()
            guard fd >= 0, fstat(fd, &s) == 0, s.st_uid == getuid(), s.st_dev == device,
                  s.st_mode & S_IFMT == S_IFDIR, s.st_flags & UInt32(SF_DATALESS) == 0 else { return nil }
            self.device = device
            self.inode = s.st_ino
        }
        init?(_ path: String, device: dev_t) {
            let fd = Files.directory(path)
            guard fd >= 0 else { return nil }
            defer { close(fd) }
            self.init(fd, device: device)
        }
    }

    struct Findings: Sendable {
        var items: [Entry] = []
        var message: String?
    }

    struct Recovery: Sendable {
        fileprivate let old: Entry
        fileprivate let trashed: Entry
        fileprivate let parent: DirectoryID
        fileprivate let trash: DirectoryID
    }

    struct Result: Sendable {
        var count = 0
        var bytes: Int64 = 0
        var recoverable: [Recovery] = []
        var mismatch = false
    }

    static let ages = [14, 30, 60, 90]
    let source: Source
    let days: Int
    let root: String
    private let home: String
    private let device: dev_t
    private let identity: DirectoryID

    init?(_ source: Source, selection: String, days: Int, locations: Locations = Locations()) {
        let home = locations.home, device = locations.device
        guard Self.ages.contains(days), !home.isEmpty, home != "/", Files.valid(home),
              selection == home + "/" + source.relative,
              let id = DirectoryID(selection, device: device),
              !FileManager.default.isUbiquitousItem(at: URL(fileURLWithPath: selection, isDirectory: true)) else { return nil }
        self.source = source
        self.days = days
        self.home = home
        self.device = device
        self.root = selection
        self.identity = id
    }

    private var validRoot: Bool { DirectoryID(root, device: device) == identity }

    private func eligible(_ entry: Entry, at now: Date, activity: Activity) -> Bool {
        guard entry.path.hasPrefix(root + "/"), Files.valid(entry.path),
              entry.stamp.dev == device, entry.stamp.allocated > 0,
              !activity.busy(entry.path), activity.valid else { return false }
        let parts = entry.path.dropFirst(root.count + 1).split(separator: "/").map(String.init)
        guard !parts.isEmpty, source.permits(parts, directory: false),
              (1..<parts.count).allSatisfy({ source.permits(Array(parts.prefix($0)), directory: true) }) else { return false }
        let fd = open(entry.path, O_EVTONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var s = stat()
        let cutoff = Int(now.timeIntervalSince1970) - days * 86_400
        guard fstat(fd, &s) == 0, Stamp(s, device: device) == entry.stamp,
              max(s.st_mtimespec.tv_sec, s.st_ctimespec.tv_sec, s.st_atimespec.tv_sec) < cutoff,
              !FileManager.default.isUbiquitousItem(at: URL(fileURLWithPath: entry.path, isDirectory: false)) else { return false }
        return true
    }

    func find(activity: Activity = .read(), now: Date = Date(), limit: Int = 120_000) -> Findings {
        guard validRoot else { return Findings(message: "Choose the folder again.") }
        guard source.available(activity) else {
            return Findings(message: "Quit the related app and finish builds before checking again.")
        }
        var result = Findings()
        var budget = min(120_000, max(0, limit))
        let deadline = ContinuousClock.now.advanced(by: .seconds(15))
        var incomplete = false
        var truncated = false
        func next() -> Bool {
            guard budget > 0, ContinuousClock.now < deadline, !Task.isCancelled else { return false }
            budget -= 1
            return true
        }
        // Keep only the largest entries from the start, even in a huge cache.
        func retain(_ entry: Entry) {
            var low = 0, high = result.items.count
            while low < high {
                let mid = (low + high) / 2
                if result.items[mid].stamp.allocated >= entry.stamp.allocated { low = mid + 1 }
                else { high = mid }
            }
            if result.items.count == 500 {
                truncated = true
                guard low < 500 else { return }
                result.items.removeLast()
            }
            result.items.insert(entry, at: low)
        }
        func walk(_ path: String, _ prefix: [String]) {
            guard budget > 0, !Task.isCancelled else { incomplete = true; return }
            let ok = Files.children(path, on: device, acceptNext: next) { name, s in
                let parts = prefix + [name]
                let child = path + "/" + name
                if s.st_mode & S_IFMT == S_IFDIR {
                    if source.permits(parts, directory: true) { walk(child, parts) }
                } else if let stamp = Stamp(s, device: device) {
                    let entry = Entry(path: child, stamp: stamp)
                    if eligible(entry, at: now, activity: activity) { retain(entry) }
                }
            }
            if !ok { incomplete = true }
        }
        walk(root, [])
        guard validRoot, !Task.isCancelled else { return Findings(message: "The check stopped. Choose the folder again.") }
        if truncated {
            result.message = "Showing the 500 largest matches. Check again after your review."
        }
        if incomplete { result.message = "Partial results. Some folders could not be checked." }
        return result
    }

    // Only the system Trash API moves the approved file. No permanent deletion,
    // shell commands, copy fallback, or operations on directories.
    static func trash(_ url: URL) throws -> URL? {
        var target: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &target)
        return target as URL?
    }

    private enum Destination {
        case verified(Entry)
        case hidden
        case mismatch
    }

    private func verify(_ destination: URL?, old: Entry, held: Int32) -> Destination {
        var st = stat()
        guard fstat(held, &st) == 0, let moved = Stamp(st, device: device),
              moved.ino == old.stamp.ino, moved.size == old.stamp.size,
              moved.modified == old.stamp.modified, moved.mtimeNsec == old.stamp.mtimeNsec,
              Files.entry(old.path, device: device)?.stamp.ino != old.stamp.ino else { return .mismatch }
        // A sandboxed app can receive a success response without a readable
        // Trash URL. Do not retain an undo token in that case.
        guard let destination else { return .hidden }
        let path = destination.path
        guard destination.isFileURL, Files.valid(path),
              (path as NSString).deletingLastPathComponent == home + "/.Trash" else { return .mismatch }
        let fd = open(path, O_EVTONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW_ANY)
        guard fd >= 0 else { return errno == EACCES || errno == EPERM ? .hidden : .mismatch }
        defer { close(fd) }
        guard fstat(fd, &st) == 0, Stamp(st, device: device) == moved else { return .mismatch }
        return .verified(Entry(path: path, stamp: moved))
    }

    func move(_ selected: [Entry], activity: () -> Activity = { .read() },
              now: () -> Date = { .now }, trash: (URL) throws -> URL? = ArchiveReview.trash) -> Result {
        var result = Result()
        guard !selected.isEmpty, selected.count <= 500, validRoot else { return result }
        var live = activity(), checked = ContinuousClock.now
        batch: for item in selected where !Task.isCancelled {
            if checked.duration(to: .now) >= .seconds(1) { live = activity(); checked = .now }
            guard source.available(live), validRoot else { break }
            guard eligible(item, at: now(), activity: live),
                  let parent = DirectoryID(item.parent, device: device) else { continue }
            let held = open(item.path, O_RDONLY | O_NONBLOCK | O_EXLOCK | O_NOFOLLOW_ANY | O_CLOEXEC)
            guard held >= 0 else { continue }
            defer { close(held) }
            var st = stat()
            let sourceURL = URL(fileURLWithPath: item.path, isDirectory: false)
            guard fstat(held, &st) == 0, Stamp(st, device: device) == item.stamp,
                  item.unchanged, validRoot,
                  DirectoryID(item.parent, device: device) == parent else { continue }
            do {
                let destination = try trash(sourceURL)
                switch verify(destination, old: item, held: held) {
                case .mismatch:
                    result.mismatch = true
                    break batch
                case .hidden: break
                case .verified(let moved):
                    if let bin = DirectoryID(moved.parent, device: device) {
                        result.recoverable.append(Recovery(old: item, trashed: moved, parent: parent, trash: bin))
                    }
                }
                result.count += 1
                result.bytes += item.stamp.allocated
            } catch { continue }
        }
        return result
    }

    /// Retain the identity of both directories and the exact post-move file
    /// stamp only in the open review. Never replace a file recreated by an app.
    func restore(_ batch: [Recovery], activity: () -> Activity = { .read() }) -> Int {
        var count = 0
        var live = activity(), checked = ContinuousClock.now
        for undo in batch where !Task.isCancelled {
            let old = undo.old, moved = undo.trashed
            if checked.duration(to: .now) >= .seconds(1) { live = activity(); checked = .now }
            guard validRoot, source.available(live), !live.busy(old.path),
                  old.path.hasPrefix(root + "/"), moved.parent == home + "/.Trash" else { continue }
            let from = Files.directory(moved.parent)
            guard from >= 0 else { continue }
            defer { close(from) }
            let to = Files.directory(old.parent)
            guard to >= 0 else { continue }
            defer { close(to) }
            var st = stat()
            guard DirectoryID(from, device: device) == undo.trash,
                  DirectoryID(to, device: device) == undo.parent,
                  fstatat(from, moved.name, &st, AT_SYMLINK_NOFOLLOW) == 0,
                  Stamp(st, device: device) == moved.stamp,
                  renameatx_np(from, moved.name, to, old.name, UInt32(RENAME_EXCL)) == 0 else { continue }
            count += 1
        }
        return count
    }
}

import Foundation
import Darwin

/// Old tool downloads are optional, whole-folder Trash candidates. None of
/// these locations are accepted by the permanent cache cleaner.
struct ToolFolders: Sendable {
    let locations: Locations

    var choices: [(Suggestion.Reason, String)] {
        let home = locations.home
        let list: [(Suggestion.Reason, String)] = [
            (.npx, home + "/.npm/_npx"),
            (.playwright, home + "/Library/Caches/ms-playwright"),
            (.symbols, home + "/Library/Developer/Xcode/iOS DeviceSupport")
        ]
        return list
    }

    private var roots: [(Suggestion.Reason, String)] {
        choices.filter { $0.1 == locations.tools }
    }

    func find(activity: Activity, now: Date) -> [Suggestion] {
        let device = locations.device
        var matches: [Suggestion] = []
        for (reason, root) in roots {
            let folders = Files.subfolders(root, on: device)
            for path in folders.prefix(150) where !Task.isCancelled {
                if let item = match(path, reason: reason, activity: activity, now: now) { matches.append(item) }
            }
        }
        return matches
    }

    func match(_ path: String, reason: Suggestion.Reason, activity: Activity, now: Date) -> Suggestion? {
        let dev = locations.device
        guard activity.valid, reason.isFolder, Files.valid(path),
              roots.contains(where: { $0.0 == reason && $0.1 == (path as NSString).deletingLastPathComponent }),
              !activity.busy(path), Files.isDirectory(path, on: dev) else { return nil }
        let name = (path as NSString).lastPathComponent
        let minDays: Int
        switch reason {
        case .npx:
            guard !Kind.npm.active(activity), name.utf8.count == 16, name.allSatisfy(\.isHexDigit),
                  Files.entry(path + "/package.json", device: dev) != nil,
                  Files.entry(path + "/package-lock.json", device: dev) != nil,
                  Files.isDirectory(path + "/node_modules", on: dev) else { return nil }
            minDays = 7
        case .playwright:
            guard ["chromium-","chromium_headless_shell-","webkit-","firefox-","ffmpeg-"].contains(where: { prefix in
                name.hasPrefix(prefix) && name.count > prefix.count && name.dropFirst(prefix.count).allSatisfy(\.isNumber)
            }), Files.entry(path + "/INSTALLATION_COMPLETE", device: dev) != nil else { return nil }
            minDays = 14
        case .symbols:
            guard !Kind.xcode.active(activity), name.hasPrefix("iPhone") || name.hasPrefix("iPad"),
                  Files.isDirectory(path + "/Symbols", on: dev),
                  !FileManager.default.fileExists(atPath: path + "/.tmp") else { return nil }
            minDays = 30
        default: return nil
        }

        let cutoff = Int(now.timeIntervalSince1970) - 86400 * minDays
        let fd = Files.directory(path)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var original = stat()
        guard fstat(fd, &original) == 0, max(original.st_mtimespec.tv_sec, original.st_ctimespec.tv_sec) < cutoff else { return nil }
        var valid = true, count = 0, total: Int64 = 0
        func measure(_ directory: String, depth: Int) {
            guard depth < 42, valid, !Task.isCancelled else { valid = false; return }
            let success = Files.children(directory, on: dev, strict: true) { name, s in
                guard valid else { return }
                count += 1
                guard count < 150_000, name != ".git", !name.hasPrefix(".env"),
                      !name.hasSuffix(".xcarchive"), !name.hasSuffix(".ipa"),
                      max(s.st_mtimespec.tv_sec, s.st_ctimespec.tv_sec) < cutoff else { valid = false; return }
                if depth == 0 {
                    if reason == .npx && !["package-lock.json","package.json","node_modules"].contains(name) { valid = false; return }
                }
                if s.st_mode & S_IFMT == S_IFDIR { measure(directory + "/" + name, depth: depth + 1) }
                if s.st_mode & S_IFMT == S_IFREG && s.st_nlink == 1 { total += Int64(s.st_blocks) * 512 }
            }
            if !success { valid = false }
        }
        measure(path, depth: 0)
        var current = stat()
        guard valid, total >= 1_000_000, fstat(fd, &current) == 0,
              let stamp = Stamp(original, device: dev, directoryBytes: total),
              stamp == Stamp(current, device: dev, directoryBytes: total) else { return nil }
        return Suggestion(file: Entry(path: path, stamp: stamp), reason: reason)
    }
}

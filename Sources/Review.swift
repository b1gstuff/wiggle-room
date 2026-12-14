import Foundation
import CryptoKit
import Darwin

struct Suggestion: Identifiable, Hashable, Sendable {
    enum Reason: String, Sendable {
        case installer, duplicate, cloud, npx, playwright, symbols
        var isFolder: Bool { [.npx, .playwright, .symbols].contains(self) }
        var title: String {
            switch self {
            case .installer: "Installer or disk image over 14 days old"
            case .npx: "npx tools"
            case .playwright: "Playwright browser files"
            case .symbols: "Xcode device symbols"
            case .duplicate: "Identical ZIP"
            case .cloud: "Downloaded from iCloud"
            }
        }
    }

    var id: String { file.path }
    let file: Entry
    let reason: Reason
    var keep: Entry? = nil
    var detail: String {
        switch reason {
        case .duplicate: "Keep \(keep?.name ?? "the original")"
        case .installer: "Check what’s inside before moving it to Trash."
        case .npx: "npx may download these tools again."
        case .playwright: "Browser tests may need a new Playwright install."
        case .symbols: "Xcode may copy these again when you debug on the device."
        case .cloud: "Keep the iCloud copy. Download it again in Finder."
        }
    }
}

struct Review: Sendable {
    let locations: Locations

    struct Findings: Sendable {
        var items: [Suggestion] = []
        var errors: [String] = []
    }

    func find(activity: Activity, now: Date) -> Findings {
        var result = Findings()
        let dev = locations.device, time = Int(now.timeIntervalSince1970)
        if locations.downloads {
            let downloads = locations.home + "/Downloads"
            var zips: [Int64: [Entry]] = [:]
            let ok = Files.children(downloads, on: dev) { name, st in
                guard !name.hasPrefix("."), let stamp = Stamp(st, device: dev),
                      stamp.allocated > 0 else { return }
                let file = Entry(path: downloads + "/" + name, stamp: stamp)
                guard !activity.openPaths.contains(file.path), stamp.modified < time - 86_400 else { return }
                let ext = (name as NSString).pathExtension.lowercased()
                if ["pkg","dmg"].contains(ext), stamp.modified < time - 14 * 86_400 {
                    result.items.append(Suggestion(file: file, reason: .installer))
                } else if ext == "zip", stamp.size > 0 {
                    zips[stamp.size, default: []].append(file)
                }
            }
            if !ok { result.errors.append("Wiggle Room can’t read Downloads. Choose the folder again.") }
            for group in zips.values where group.count > 1 {
                var known: [Data: Entry] = [:]
                for file in group.sorted(by: { ($0.name.count, $0.stamp.modified, $0.path) < ($1.name.count, $1.stamp.modified, $1.path) }) {
                    guard !Task.isCancelled, let digest = Self.digest(file) else { continue }
                    if let original = known[digest], original.stamp.ino != file.stamp.ino {
                        result.items.append(Suggestion(file: file, reason: .duplicate, keep: original))
                    } else { known[digest] = file }
                }
            }
        }
        result.items += ToolFolders(locations: locations).find(activity: activity, now: now)
        result.items.sort { $0.file.stamp.allocated > $1.file.stamp.allocated }
        return result
    }

    static func digest(_ entry: Entry) -> Data? {
        guard entry.unchanged else { return nil }
        let fd = open(entry.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let stream = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? stream.close() }
        var st = stat()
        guard fstat(fd, &st) == 0, Stamp(st, device: entry.stamp.dev) == entry.stamp else { return nil }
        var hash = SHA256()
        do {
            while let chunk = try stream.read(upToCount: 1024 * 1024), !chunk.isEmpty {
                if Task.isCancelled { return nil }
                hash.update(data: chunk)
            }
        } catch { return nil }
        guard entry.unchanged else { return nil }
        return Data(hash.finalize())
    }

    func cloudFiles(_ paths: [String], activity: Activity = .read()) -> Findings {
        var found = Findings()
        let dev = locations.device
        var entries = Set<Entry>()
        var skipped = 0
        let cutoff = Int(Date().timeIntervalSince1970) - 14 * 86400
        guard activity.valid else { return Findings(errors: ["Couldn’t check running apps. Try again."]) }
        for path in Set(paths) {
            if Files.isDirectory(path, on: dev) {
                guard FileManager.default.isUbiquitousItem(at: URL(fileURLWithPath: path)) ||
                        path == locations.home + "/Library/Mobile Documents/com~apple~CloudDocs" else {
                    skipped += 1
                    continue
                }
                let complete = Files.children(path, on: dev) { name, st in
                    guard !name.hasPrefix("."), let stamp = Stamp(st, device: dev),
                          stamp.allocated >= 10_000_000, stamp.modified < cutoff,
                          st.st_atimespec.tv_sec < cutoff else { return }
                    let file = Entry(path: path + "/" + name, stamp: stamp)
                    if !activity.openPaths.contains(file.path), Self.synced(file) { entries.insert(file) }
                }
                if !complete { skipped += 1 }
            } else if let file = Files.entry(path, device: dev), file.stamp.allocated > 0,
                      !activity.openPaths.contains(path), Self.synced(file) {
                entries.insert(file)
            } else { skipped += 1 }
        }
        found.items = entries.sorted { $0.stamp.allocated > $1.stamp.allocated }.map { Suggestion(file: $0, reason: .cloud) }
        if skipped > 0 {
            found.errors.append("Skipped \(skipped) selections. Choose fully synced iCloud files with a local copy.")
        }
        return found
    }

    static func synced(_ entry: Entry) -> Bool {
        let url = URL(fileURLWithPath: entry.path)
        guard entry.unchanged, FileManager.default.isUbiquitousItem(at: url),
              let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemIsUploadedKey,
                .ubiquitousItemIsUploadingKey, .ubiquitousItemIsDownloadingKey,
                .ubiquitousItemHasUnresolvedConflictsKey, .ubiquitousItemDownloadingStatusKey,
                .ubiquitousItemUploadingErrorKey, .ubiquitousItemDownloadingErrorKey]),
              values.isUbiquitousItem == true, values.ubiquitousItemIsUploaded == true,
              values.ubiquitousItemIsUploading == false, values.ubiquitousItemIsDownloading == false,
              values.ubiquitousItemHasUnresolvedConflicts == false,
              values.ubiquitousItemDownloadingStatus == .current,
              values.ubiquitousItemUploadingError == nil, values.ubiquitousItemDownloadingError == nil
        else { return false }
        return true
    }

    /// Called only with the exact selection shown in the approval screen. A
    /// failed offload or Trash operation never falls back to permanent deletion.
    func apply(_ selection: [Suggestion], activity: Activity = .read()) -> (done: Int, bytes: Int64) {
        guard activity.valid else { return (0,0) }
        let approved = Set(selection.map(\.id))
        var done = 0, bytes: Int64 = 0
        var live = activity
        var checked = Date()
        for item in selection where !Task.isCancelled {
            if Date().timeIntervalSince(checked) > 1.5 {
                live = .read()
                checked = Date()
            }
            guard live.valid else { break }
            let file = item.file, url = URL(fileURLWithPath: item.file.path)
            guard !live.openPaths.contains(file.path) else { continue }
            if !item.reason.isFolder && !file.unchanged { continue }
            do {
                switch item.reason {
                case .cloud:
                    guard Self.synced(file) else { continue }
                    try FileManager.default.evictUbiquitousItem(at: url)
                case .npx, .playwright, .symbols:
                    let tools = ToolFolders(locations: locations)
                    guard tools.match(file.path, reason: item.reason, activity: live, now: Date()) == item,
                          !FileManager.default.isUbiquitousItem(at: url) else { continue }
                    try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                case .duplicate, .installer:
                    guard locations.downloads, file.parent == locations.home + "/Downloads" else { continue }
                    if item.reason == .duplicate {
                        guard let keep = item.keep, !approved.contains(keep.path), keep.parent == file.parent,
                              file.stamp.ino != keep.stamp.ino, file.name.lowercased().hasSuffix(".zip"),
                              let saved = Self.digest(keep), Self.digest(file) == saved, keep.unchanged else { continue }
                    } else {
                        guard ["dmg","pkg"].contains(url.pathExtension.lowercased()),
                              file.stamp.modified < Int(Date().timeIntervalSince1970) - 14 * 86_400 else { continue }
                    }
                    guard file.unchanged, !FileManager.default.isUbiquitousItem(at: url) else { continue }
                    try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                }
                done += 1
                bytes += file.stamp.allocated
            } catch { continue }
        }
        return (done,bytes)
    }
}

import Foundation
import Darwin
import AppKit

struct Capacity: Sendable {
    let free: Int64
    let total: Int64

    static func read(_ path: String = NSHomeDirectory()) -> Self? {
        var fs = statfs()
        guard statfs(path, &fs) == 0 else { return nil }
        return Self(free: Int64(fs.f_bavail) * Int64(fs.f_bsize),
                    total: Int64(fs.f_blocks) * Int64(fs.f_bsize))
    }
}

func space(_ bytes: Int64, short: Bool = false) -> String {
    if bytes == 0 { return "0 KB" }
    let value = Double(max(0, bytes))
    if value >= 1e9 {
        return String(format: short && value >= 100e9 ? "%.0f GB" : "%.1f GB", value / 1e9)
    }
    if value >= 1e6 { return String(format: "%.0f MB", value / 1e6) }
    if value >= 1000 { return String(format: "%.0f KB", value / 1000) }
    return "\(bytes) B"
}

struct Stamp: Sendable, Equatable {
    let dev: dev_t
    let ino: ino_t
    let size: Int64
    let allocated: Int64
    let modified: Int
    let mtimeNsec: Int
    let changed: Int
    let ctimeNsec: Int

    init?(_ s: stat, device: dev_t, directoryBytes: Int64? = nil) {
        if directoryBytes != nil {
            guard s.st_mode & S_IFMT == S_IFDIR else { return nil }
        } else {
            guard s.st_mode & S_IFMT == S_IFREG, s.st_nlink == 1 else { return nil }
        }
        guard s.st_uid == getuid(),
              s.st_dev == device, s.st_flags & (UInt32(SF_DATALESS) | UInt32(UF_IMMUTABLE) | UInt32(UF_APPEND)) == 0,
              s.st_size >= 0, s.st_blocks >= 0 else { return nil }
        dev = s.st_dev
        ino = s.st_ino
        size = s.st_size
        allocated = directoryBytes ?? Int64(s.st_blocks) * 512
        modified = s.st_mtimespec.tv_sec
        mtimeNsec = s.st_mtimespec.tv_nsec
        changed = s.st_ctimespec.tv_sec
        ctimeNsec = s.st_ctimespec.tv_nsec
    }
}

struct Entry: Sendable, Hashable {
    let path: String
    let stamp: Stamp
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.path == rhs.path && lhs.stamp == rhs.stamp }
    func hash(into hasher: inout Hasher) { hasher.combine(path) }

    var name: String { (path as NSString).lastPathComponent }
    var parent: String { (path as NSString).deletingLastPathComponent }
    var unchanged: Bool { Files.entry(path, device: stamp.dev) == self }
}

/// All paths entering the scanner are absolute, physical paths. Never resolve a
/// user-supplied link into a cleanup target. stat and unlink share a directory fd.
enum Files {
    static func valid(_ path: String) -> Bool {
        path.hasPrefix("/") && !path.contains("\0") && !path.contains("//") &&
        !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
    }

    static func directory(_ path: String) -> Int32 {
        guard valid(path) else { return -1 }
        return open(path, O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW_ANY)
    }

    static func isDirectory(_ path: String, on dev: dev_t, owned: Bool = true) -> Bool {
        let fd = directory(path)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var s = stat()
        return fstat(fd, &s) == 0 && s.st_dev == dev && (!owned || s.st_uid == getuid()) &&
            s.st_flags & UInt32(SF_DATALESS) == 0
    }

    static func device(_ path: String) -> dev_t? {
        let fd = directory(path)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var s = stat()
        return fstat(fd, &s) == 0 ? s.st_dev : nil
    }

    static func entry(_ path: String, device: dev_t) -> Entry? {
        guard valid(path) else { return nil }
        let fd = open(path, O_EVTONLY | O_NOFOLLOW_ANY | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var s = stat()
        guard fstat(fd, &s) == 0, let stamp = Stamp(s, device: device) else { return nil }
        return Entry(path: path, stamp: stamp)
    }

    /// The caller checks the approved root and activity again before invoking this.
    /// No recursive delete, no wildcard expansion and no following links.
    static func removeCacheFile(_ file: Entry, under root: String) -> Bool {
        guard valid(file.path), valid(root), file.path.hasPrefix(root + "/"),
              isDirectory(root, on: file.stamp.dev) else { return false }
        let fd = directory(file.parent)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        let held = openat(fd, file.name, O_RDONLY | O_NONBLOCK | O_EXLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard held >= 0 else { return false }
        defer { close(held) }
        var s = stat()
        guard fstat(fd, &s) == 0, s.st_uid == getuid(), s.st_dev == file.stamp.dev,
              fstat(held, &s) == 0, Stamp(s, device: file.stamp.dev) == file.stamp,
              fstatat(fd, file.name, &s, AT_SYMLINK_NOFOLLOW) == 0,
              Stamp(s, device: file.stamp.dev) == file.stamp else { return false }
        return unlinkat(fd, file.name, 0) == 0
    }

    /// Read one directory at a time through the already validated descriptor.
    /// Reject filenames which cannot make a lossless trip through Swift.
    static func children(_ path: String, on dev: dev_t, allowSystemParent: Bool = false, strict: Bool = false,
                         acceptNext: () -> Bool = { true }, visit: (String, stat) -> Void) -> Bool {
        let fd = directory(path)
        guard fd >= 0 else { return false }
        var root = stat()
        guard fstat(fd, &root) == 0, root.st_dev == dev, root.st_flags & UInt32(SF_DATALESS) == 0,
              root.st_uid == getuid() || allowSystemParent, let dir = fdopendir(fd) else {
            close(fd)
            return false
        }
        defer { closedir(dir) }
        while !Task.isCancelled {
            errno = 0
            guard let item = readdir(dir) else { return errno == 0 }
            let count = Int(item.pointee.d_namlen)
            let name = withUnsafeBytes(of: &item.pointee.d_name) {
                String(bytes: $0.prefix(count), encoding: .utf8)
            }
            if name == "." || name == ".." { continue }
            // Count even malformed, inaccessible and nonlocal entries before stat.
            guard acceptNext() else { return false }
            guard let name, !name.contains("/") else { if strict { return false }; continue }
            var st = stat()
            guard fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0, st.st_dev == dev,
                  st.st_uid == getuid(), st.st_flags & UInt32(SF_DATALESS) == 0 else {
                if strict { return false }
                continue
            }
            visit(name, st)
        }
        return false
    }

    static func subfolders(_ path: String, on device: dev_t, system: Bool = false) -> [String] {
        var result: [String] = []
        _ = children(path, on: device, allowSystemParent: system) { name, st in
            if st.st_mode & S_IFMT == S_IFDIR { result.append(path + "/" + name) }
        }
        return result
    }
}

struct Activity: Sendable {
    var commands: Set<String> = []
    var openPaths: Set<String> = []
    var valid = true

    func busy(_ path: String) -> Bool {
        openPaths.contains(path) || openPaths.contains(where: { $0.hasPrefix(path + "/") })
    }

    // No external process, shell, command arguments or inventory of open paths.
    // AppKit doesn't enumerate command-line installs. Also require a minimum
    // file age, unchanged metadata and a nonblocking file lock before unlinking.
    static func read() -> Self {
        let apps = NSWorkspace.shared.runningApplications
        var names = Set<String>()
        for app in apps where !app.isTerminated {
            if let name = app.localizedName { names.insert(name.lowercased()) }
            if let id = app.bundleIdentifier { names.insert(id.lowercased()) }
            if let name = app.executableURL?.lastPathComponent { names.insert(name.lowercased()) }
        }
        return Self(commands: names, valid: !names.isEmpty)
    }
}

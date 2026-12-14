import Foundation
import Darwin
import CryptoKit

/// Metadata only. Drill-down uses this single snapshot, never a path supplied by a row.
struct LensNode: Identifiable, Sendable {
    let name: String
    let id: ino_t
    let created: Int
    let bytes: Int64
    let folders: [LensNode]?
    let totalRows: Int
    var shared = false

    var isFolder: Bool { folders != nil }

    func matches(_ path: String, on device: dev_t) -> Bool {
        guard Files.valid(path) else { return false }
        let fd = open(path, O_EVTONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var s = stat()
        return fstat(fd, &s) == 0 && s.st_dev == device && s.st_uid == getuid() &&
            s.st_ino == id && s.st_birthtimespec.tv_sec == created &&
            s.st_flags & UInt32(SF_DATALESS) == 0 &&
            s.st_mode & S_IFMT == (isFolder ? S_IFDIR : S_IFREG)
    }
}

/// APFS clone IDs identify the data stream, not the resource fork or metadata.
/// Read only attributes of the already-enumerated child and fall back to st_blocks
/// unless the response describes the same regular file on this volume.
private struct LensStream: Hashable {
    let id: UInt64
    let logical: Int64
    let allocated: Int64

    static func supported(_ fd: Int32) -> Bool {
        var fs = statfs()
        guard fstatfs(fd, &fs) == 0 else { return false }
        return withUnsafeBytes(of: &fs.f_fstypename) {
            $0.prefix(while: { $0 != 0 }).elementsEqual("apfs".utf8)
        }
    }

    // getattrlist(2) packs fields in attribute order with four-byte alignment.
    // The two UInt32 common fields keep all following 64-bit fields aligned.
    private struct Reply {
        var length: UInt32 = 0
        var returned = attribute_set_t()
        var device: dev_t = 0
        var type: UInt32 = 0
        var inode: UInt64 = 0
        var logical: Int64 = 0
        var allocated: Int64 = 0
        var stream: UInt64 = 0
    }

    static func read(_ fd: Int32, child: String, matching file: stat) -> Self? {
        var attributes = attrlist()
        attributes.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        attributes.commonattr = UInt32(ATTR_CMN_RETURNED_ATTRS) | UInt32(ATTR_CMN_DEVID | ATTR_CMN_OBJTYPE | ATTR_CMN_FILEID)
        attributes.fileattr = UInt32(ATTR_FILE_DATALENGTH | ATTR_FILE_DATAALLOCSIZE)
        attributes.forkattr = UInt32(ATTR_CMNEXT_CLONEID)
        let flags = UInt(FSOPT_ATTR_CMN_EXTENDED | FSOPT_NOFOLLOW)
        var reply = Reply()
        guard MemoryLayout<Reply>.size == 64,
              getattrlistat(fd, child, &attributes, &reply, MemoryLayout<Reply>.size, flags) == 0,
              reply.length == 64, reply.returned.commonattr == attributes.commonattr,
              reply.returned.fileattr == attributes.fileattr, reply.returned.forkattr == attributes.forkattr,
              reply.device == file.st_dev, reply.type == VREG.rawValue, reply.inode == file.st_ino,
              reply.stream > 0, reply.stream != .max, reply.logical == file.st_size, reply.logical > 0,
              reply.allocated > 0, reply.allocated <= file.st_blocks * 512 else { return nil }
        return Self(id: reply.stream, logical: reply.logical, allocated: reply.allocated)
    }
}

struct FolderLens: Sendable {
    let home: String
    let device: dev_t
    var limit = 150_000

    struct Snapshot: Sendable {
        let root: LensNode
        let date: Date
        let partial: Bool
    }

    private static func permitted(_ name: String) -> Bool {
        let lower = name.lowercased()
        return !["cloudstorage", "mobile documents", "icloud drive", "dropbox", "google drive",
                 "onedrive", ".trash", ".trashes", ".fileprovider"].contains(lower) &&
            !lower.hasPrefix("onedrive - ") && !lower.hasSuffix(".icloud")
    }

    func allows(_ path: String) -> Bool {
        guard Files.valid(home), home != "/", Files.valid(path), path.hasPrefix(home + "/") else { return false }
        let parts = path.dropFirst(home.count + 1).split(separator: "/")
        guard !parts.isEmpty, parts.count > 1 || parts[0].lowercased() != "library" else { return false }
        return parts.allSatisfy { Self.permitted(String($0)) }
    }

    func measure(_ path: String) -> Snapshot? {
        guard allows(path), !Task.isCancelled else { return nil }
        // Check for a cloud placeholder before opening the directory for enumeration.
        let fd = open(path, O_EVTONLY | O_NOFOLLOW_ANY | O_DIRECTORY | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var identity = stat()
        guard fstat(fd, &identity) == 0, identity.st_uid == getuid(), identity.st_dev == device,
              identity.st_flags & UInt32(SF_DATALESS) == 0 else { return nil }
        // Desktop and Documents can be iCloud-backed without being under Mobile Documents.
        // Local directories commonly omit isUbiquitousItem, even on the startup disk.
        let picked = URL(fileURLWithPath: path, isDirectory: true)
        guard let placement = try? picked.resourceValues(forKeys: [.volumeIsLocalKey, .isUbiquitousItemKey]),
              placement.volumeIsLocal == true, placement.isUbiquitousItem != true else { return nil }
        var walker = Walker(device: device, left: limit, trackStreams: LensStream.supported(fd))
        guard let root = walker.read(Files.directory(path), (path as NSString).lastPathComponent,
                                     expected: identity.st_ino, depth: 0),
              !Task.isCancelled, root.matches(path, on: device) else { return nil }
        return Snapshot(root: root, date: Date(), partial: walker.partial)
    }

    private struct Walker {
        let device: dev_t
        var left: Int
        let trackStreams: Bool
        var streams: Set<LensStream> = []
        let deadline = ContinuousClock.now.advanced(by: .seconds(15))
        var partial = false
        var visited: Set<ino_t> = []

        // Each call consumes its file descriptor. Child lookups stay relative to the
        // open parent. A renamed or replaced child must pass the inode check again.
        mutating func read(_ fd: Int32, _ name: String, expected: ino_t, depth: Int) -> LensNode? {
            guard fd >= 0 else { return nil }
            var root = stat()
            guard fstat(fd, &root) == 0, root.st_dev == device, root.st_ino == expected,
                  root.st_uid == getuid(), root.st_flags & UInt32(SF_DATALESS) == 0,
                  visited.insert(expected).inserted, let dir = fdopendir(fd) else {
                close(fd)
                return nil
            }
            defer { closedir(dir) }
            var bytes: Int64 = 0
            var children: [LensNode] = []
            while true {
                if Task.isCancelled { return nil }
                guard left > 0, ContinuousClock.now < deadline else { partial = true; break }
                errno = 0
                guard let item = readdir(dir) else {
                    if errno != 0 { partial = true }
                    break
                }
                let length = Int(item.pointee.d_namlen)
                guard let child = withUnsafeBytes(of: &item.pointee.d_name, {
                    String(bytes: $0.prefix(length), encoding: .utf8)
                }), !child.contains("/"), !child.contains("\0") else { partial = true; continue }
                if child == "." || child == ".." { continue }
                left -= 1
                var s = stat()
                guard fstatat(fd, child, &s, AT_SYMLINK_NOFOLLOW) == 0, s.st_dev == device,
                      s.st_flags & UInt32(SF_DATALESS) == 0, s.st_uid == getuid() else {
                    partial = true
                    continue
                }
                let node: LensNode
                switch s.st_mode & S_IFMT {
                case S_IFDIR:
                    guard depth < 32, FolderLens.permitted(child),
                          let nested = read(openat(fd, child, O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW),
                                            child, expected: s.st_ino, depth: depth + 1) else {
                        partial = true
                        continue
                    }
                    node = nested
                case S_IFREG:
                    guard visited.insert(s.st_ino).inserted else { continue }
                    guard !child.lowercased().hasSuffix(".icloud"), s.st_blocks >= 0,
                          s.st_blocks <= Int64.max / 512 else { partial = true; continue }
                    var contribution = s.st_blocks * 512
                    var shared = false
                    if trackStreams, contribution > 0, s.st_size > 0,
                       let stream = LensStream.read(fd, child: child, matching: s),
                       !streams.insert(stream).inserted {
                        contribution -= stream.allocated
                        shared = true
                    }
                    node = LensNode(name: child, id: s.st_ino, created: s.st_birthtimespec.tv_sec,
                                    bytes: contribution, folders: nil, totalRows: 0, shared: shared)
                default:
                    continue
                }
                guard bytes <= Int64.max - node.bytes else { partial = true; continue }
                bytes += node.bytes
                children.append(node)
            }
            let count = children.count
            children.sort { $0.bytes == $1.bytes ? $0.id < $1.id : $0.bytes > $1.bytes }
            return LensNode(name: name, id: root.st_ino, created: root.st_birthtimespec.tv_sec, bytes: bytes,
                            folders: Array(children.prefix(100)), totalRows: count)
        }
    }
}

/// One explicit reference point. No names, paths, bookmarks or file-level history.
struct LensBaseline: Codable, Sendable {
    static let key = "folderLens.v1"
    private let salt: UUID
    private let rootID: String
    private var sizes: [String: Int64]
    let date: Date

    private static func token(_ node: LensNode, salt: UUID) -> String {
        let input = "\(salt.uuidString)/\(node.id)/\(node.created)"
        return Data(SHA256.hash(data: Data(input.utf8))).base64EncodedString()
    }

    init?(_ snapshot: FolderLens.Snapshot) {
        guard !snapshot.partial else { return nil }
        salt = UUID()
        rootID = Self.token(snapshot.root, salt: salt)
        sizes = [:]
        date = snapshot.date
        var queue = [snapshot.root]
        var offset = 0
        while offset < queue.count && offset < 512 {
            let item = queue[offset]
            sizes[Self.token(item, salt: salt)] = item.bytes
            offset += 1
            if queue.count < 512, let rows = item.folders {
                queue.append(contentsOf: rows.lazy.filter(\.isFolder).prefix(512 - queue.count))
            }
        }
    }

    func matches(_ snapshot: FolderLens.Snapshot) -> Bool {
        !snapshot.partial && rootID == Self.token(snapshot.root, salt: salt)
    }

    func change(for node: LensNode) -> Int64? {
        guard node.isFolder, let before = sizes[Self.token(node, salt: salt)], before >= 0 else { return nil }
        return node.bytes - before
    }
}

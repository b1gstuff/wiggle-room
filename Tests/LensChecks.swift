import Foundation
import Darwin

/// Synthetic account tree only. This test never asks macOS for folder access.
func runLensChecks() throws {
    struct LensFailure: Error, CustomStringConvertible {
        let description: String
        init(_ text: String) { description = text }
    }
    var passed = 0
    func expect(_ value: Bool, _ why: String) throws {
        if !value { throw LensFailure(why) }
        passed += 1
    }
    let fm = FileManager.default
    // Foundation shortens /private/var to /var, which would violate O_NOFOLLOW_ANY.
    guard let physical = realpath(fm.temporaryDirectory.path, nil) else { throw LensFailure("No test directory") }
    defer { free(physical) }
    let base = String(cString: physical) + "/LensTests-" + UUID().uuidString
    try fm.createDirectory(atPath: base, withIntermediateDirectories: false)
    defer { try? fm.removeItem(atPath: base) }
    guard let device = Files.device(base) else { throw LensFailure("No test device") }
    let home = base + "/test-account", path = home + "/Review-these", sub = path + "/Test-project"
    let outside = base + "/outside", link = home + "/alias"
    let lens = FolderLens(home: home, device: device)
    func folder(_ path: String) throws {
        try fm.createDirectory(atPath: path, withIntermediateDirectories: true)
    }
    func write(_ path: String, _ bytes: Int) throws -> Int64 {
        try Data(repeating: 0x4C, count: bytes).write(to: URL(fileURLWithPath: path))
        var file = stat()
        guard lstat(path, &file) == 0 else { throw LensFailure("No synthetic file") }
        return file.st_blocks * 512
    }
    func scan(_ path: String) throws -> FolderLens.Snapshot {
        guard let value = lens.measure(path) else { throw LensFailure("Expected folder snapshot") }
        return value
    }
    try folder(sub)
    try folder(outside)
    _ = try write(outside + "/Private", 500_000)
    try fm.createSymbolicLink(atPath: link, withDestinationPath: path)
    try fm.createSymbolicLink(atPath: sub + "/fake", withDestinationPath: outside)
    try fm.createSymbolicLink(atPath: path + "/pointer", withDestinationPath: outside + "/Private")
    let first = try write(sub + "/Only-count-me-once", 80_000)
    try fm.linkItem(atPath: sub + "/Only-count-me-once", toPath: sub + "/Second-name")
    let second = try write(path + "/Small", 5000)
    try expect(!lens.allows(home) && !lens.allows(home + "/") && !lens.allows("/"), "Reject broad roots")
    try expect(!lens.allows(home + "/Library") && !lens.allows(home + "/Library/CloudStorage/Sample") &&
               !lens.allows(home + "/Library/Mobile Documents/Foo"), "Reject cloud roots")
    try expect(!lens.allows(outside) && !lens.allows(home + "/../outside") &&
               !lens.allows(home + "2/sub"), "Stay within the selected account")
    try expect(lens.measure(link) == nil && lens.measure(link + "/Test-project") == nil, "Reject symlink components")
    try expect(FolderLens(home: home, device: -1).measure(path) == nil, "Wrong device")
    let before = try scan(path)
    try expect(before.root.bytes == first + second && !before.partial, "Deduplicate hard links, skip symlinks")
    try expect(before.root.folders?.count == 2 && before.root.folders?.first?.name == "Test-project", "Largest first")
    try expect(before.root.folders?.first?.folders?.count == 1, "Drill into a measured subfolder")
    try expect(before.root.matches(path, on: device) && !before.root.matches(link, on: device), "Recheck Finder target")
    guard let point = LensBaseline(before) else { throw LensFailure("Save full measurement") }
    let encoded = try JSONEncoder().encode(point)
    let json = String(decoding: encoded, as: UTF8.self)
    try expect(!json.contains("Test-project") && !json.contains("Review-these") &&
               !json.contains("Small") && !json.contains("test-account"), "No paths or names in saved data")
    let previous = try JSONDecoder().decode(LensBaseline.self, from: encoded)
    let extra = try write(sub + "/New", 96_000)
    let after = try scan(path)
    try expect(previous.matches(after) && previous.change(for: after.root) == extra, "Remember growth")
    if let nested = after.root.folders?.first {
        try expect(previous.change(for: nested) == extra, "Attribute nested growth")
    } else { throw LensFailure("No project") }
    let elsewhere = try scan(sub)
    try expect(!previous.matches(elsewhere), "Do not mix folders")
    let limited = FolderLens(home: home, device: device, limit: 1)
    guard let partial = limited.measure(path) else { throw LensFailure("Expected bounded result") }
    try expect(partial.partial && LensBaseline(partial) == nil && !previous.matches(partial), "Do not compare partial totals")
    try folder(path + "/CloudStorage")
    _ = try write(path + "/CloudStorage/Do-not-read", 300_000)
    let skipped = try scan(path)
    try expect(skipped.partial && skipped.root.bytes == after.root.bytes, "Skip provider directories")
    let many = home + "/Many"
    try folder(many)
    var total: Int64 = 0
    for i in 0..<105 { total += try write(many + "/item-" + String(i), 8) }
    let bounded = try scan(many)
    try expect(bounded.root.totalRows == 105 && bounded.root.folders?.count == 100 &&
               bounded.root.bytes == total && !bounded.partial, "Display cap does not truncate aggregate sizes")
    let deep = home + "/Deep"
    try folder(deep + String(repeating: "/Nested", count: 40))
    let deepScan = try scan(deep)
    try expect(deepScan.partial, "Bound depth")
    let clones = home + "/Clones"
    try folder(clones)
    let original = clones + "/Original", copy = clones + "/Copy"
    let originalBytes = try write(original, 131_072)
    let independentBytes = try write(clones + "/Independent", 131_072)
    _ = try write(clones + "/Empty", 0)
    _ = try write(clones + "/Another empty file", 0)
    let independent = try scan(clones)
    try expect(independent.root.bytes == originalBytes + independentBytes && independent.root.totalRows == 4 &&
               independent.root.folders?.contains(where: \.shared) == false, "Equal sizes and empty files do not prove sharing")
    if clonefile(original, copy, UInt32(CLONE_NOFOLLOW)) == 0 {
        let together = try scan(clones)
        try expect(together.root.bytes == independent.root.bytes && together.root.totalRows == 5 &&
                   together.root.folders?.filter(\.shared).count == 1, "Count a pure APFS data clone once, retain both rows")
        let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: copy))
        try handle.seek(toOffset: 65_536)
        try handle.write(contentsOf: Data([0x38]))
        try handle.close()
        var changed = stat()
        guard lstat(copy, &changed) == 0 else { throw LensFailure("Missing clone") }
        let separated = try scan(clones)
        try expect(separated.root.bytes == independent.root.bytes + changed.st_blocks * 512 &&
                   separated.root.folders?.contains(where: \.shared) == false, "Diverged clone with unchanged length counts separately")
    } else if errno != ENOTSUP && errno != ENOSYS {
        throw LensFailure("Could not create synthetic clone")
    }
    try expect(fm.fileExists(atPath: outside + "/Private") && fm.fileExists(atPath: path + "/Small"), "Inspection leaves files intact")
    print("Folder lens passed \(passed) checks.")
}

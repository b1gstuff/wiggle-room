import Foundation
import Darwin

// The test trash is a disposable directory inside this test's own fixture.
// The macOS Trash API is deliberately never called by these checks.
func runArchiveChecks() throws {
    struct Failure: Error { let message: String }
    var checks = 0
    func expect(_ success: Bool, _ why: String) throws {
        guard success else { throw Failure(message: why) }
        checks += 1
    }
    let fm = FileManager.default
    guard let local = realpath(fm.temporaryDirectory.path, nil) else { throw Failure(message: "temporary directory") }
    defer { free(local) }
    let base = String(cString: local) + "/Review-" + UUID().uuidString
    try fm.createDirectory(atPath: base, withIntermediateDirectories: false)
    defer { try? fm.removeItem(atPath: base) }
    let locations = Locations(home: base)
    let later = Date().addingTimeInterval(35 * 86400)
    let idle = Activity()
    let logs = base + "/Library/Logs"
    let bin = base + "/.Trash"
    func folder(_ path: String) throws {
        try fm.createDirectory(atPath: path, withIntermediateDirectories: true)
    }
    func file(_ path: String, _ byte: UInt8 = 0x41) throws {
        try folder((path as NSString).deletingLastPathComponent)
        try Data(repeating: byte, count: 8192).write(to: URL(fileURLWithPath: path))
    }
    func selected(_ source: ArchiveReview.Source) throws -> ArchiveReview {
        let path = base + "/" + source.relative
        guard let review = ArchiveReview(source, selection: path, days: 30, locations: locations) else {
            throw Failure(message: "failed to open fixture")
        }
        return review
    }
    var requests = 0
    func mock(_ source: URL) throws -> URL? {
        guard source.path.hasPrefix(logs + "/") else { throw Failure(message: "outside fixture") }
        requests += 1
        let destination = URL(fileURLWithPath: bin + "/" + source.lastPathComponent)
        try fm.moveItem(at: source, to: destination)
        return destination
    }

    try folder(bin)
    let first = logs + "/Sample/archived.log.2.gz", second = logs + "/DiagnosticReports/App.ips"
    let hard = logs + "/hard.log", other = base + "/Other"
    for path in [first, second, hard, logs + "/.env.log", logs + "/logs.db", logs + "/notes.md",
                 logs + "/wrong\nname.log", logs + "/.secret/data.log", other + "/real.log"] {
        try file(path)
    }
    try fm.linkItem(atPath: hard, toPath: base + "/hardlink")
    try fm.createSymbolicLink(atPath: logs + "/symlink.log", withDestinationPath: first)
    try fm.createSymbolicLink(atPath: logs + "/nested", withDestinationPath: other)
    try expect(ArchiveReview(.logs, selection: base, days: 30, locations: locations) == nil, "home refused")
    try expect(ArchiveReview(.logs, selection: logs, days: 0, locations: locations) == nil, "no zero age")
    try expect(ArchiveReview(.gradle, selection: logs, days: 30, locations: locations) == nil, "wrong folder")
    let review = try selected(.logs)
    try expect(review.find(activity: idle).items.isEmpty, "no fresh logs")
    let found = review.find(activity: idle, now: later).items
    try expect(Set(found.map(\.path)) == [first, second], "strict files and no links")
    let sel = found.filter { $0.path == first }
    func attempt(_ selection: [Entry], _ activity: Activity = Activity()) -> ArchiveReview.Result {
        review.move(selection, activity: { activity }, now: { later }, trash: mock)
    }
    try expect(attempt([], idle).count == 0, "no selection")
    try expect(attempt(sel, Activity(valid: false)).count == 0, "unknown activity")
    try expect(attempt(sel, Activity(openPaths: [first])).count == 0, "newly busy")
    let locked = open(first, O_RDONLY | O_NONBLOCK | O_EXLOCK)
    try expect(locked >= 0, "fixture lock")
    try expect(attempt(sel).count == 0, "skip locked file")
    close(locked)
    try expect(requests == 0, "blocked operations never request trash")
    let failed = review.move(sel, activity: { idle }, now: { later }, trash: { _ in throw Failure(message:"trash unavailable") })
    try expect(failed.count == 0 && fm.fileExists(atPath: first), "no fallback on failure")
    let moved = attempt(sel)
    try expect(requests == 1 && moved.count == 1 && moved.recoverable.count == 1 && moved.bytes > 0, "verified trash")
    try expect(!fm.fileExists(atPath: first) && fm.fileExists(atPath: second), "only selected file")
    try expect(review.restore(moved.recoverable, activity: { idle }) == 1 && fm.fileExists(atPath: first), "restore batch")
    try expect(review.restore(moved.recoverable, activity: { idle }) == 0, "already restored")
    let restored = review.find(activity: idle, now: later).items.filter { $0.path == first }
    let again = attempt(restored)
    try file(first, 9)
    try expect(again.count == 1 && review.restore(again.recoverable, activity: { idle }) == 0, "never replace")
    let protected = try Data(contentsOf: URL(fileURLWithPath: first))
    try expect(protected.first == 9, "newer file kept")
    try file(second, 2)
    try expect(attempt(found).count == 0, "changed file skipped")
    let hidden = logs + "/hidden-trash.log", mismatch = logs + "/mismatch.log", untouched = logs + "/untouched.log"
    for path in [hidden, mismatch, untouched] { try file(path) }
    let testItems = review.find(activity: idle, now: later).items
    let privateTrash = review.move(testItems.filter { $0.path == hidden }, activity: { idle }, now: { later }) {
        _ = try mock($0)
        return nil
    }
    try expect(privateTrash.count == 1 && privateTrash.recoverable.isEmpty && !privateTrash.mismatch,
               "Finder fallback for missing Trash URL")
    let challenge = testItems.filter { $0.path == mismatch } + testItems.filter { $0.path == untouched }
    let unexpected = review.move(challenge, activity: { idle }, now: { later }) {
        _ = try mock($0)
        return URL(fileURLWithPath: bin + "/hidden-trash.log")
    }
    try expect(unexpected.mismatch && unexpected.count == 0 && unexpected.recoverable.isEmpty &&
               fm.fileExists(atPath: untouched), "wrong destination stops batch without claiming success")
    var seen = 0
    let complete = Files.children(logs, on: locations.device, acceptNext: { seen < 1 }) { _,_ in seen += 1 }
    try expect(!complete && seen == 1, "stop predicate ends enumeration")
    let limited = review.find(activity: idle, now: later, limit: 3)
    try expect(limited.message != nil && limited.items.count <= 3, "bounded enumeration marks partial")
    for n in 0..<501 { try file(logs + "/sample-\(n).log") }
    let largest = logs + "/largest.log"
    try Data(repeating: 3, count: 120_000).write(to: URL(fileURLWithPath: largest))
    let capped = review.find(activity: idle, now: later)
    try expect(capped.message != nil && capped.items.count == 500 && capped.items.first?.path == largest,
               "bound the review to the largest 500 matches")
    let valid = capped.items
    try fm.moveItem(atPath: logs, toPath: logs + ".original")
    try fm.createSymbolicLink(atPath: logs, withDestinationPath: logs + ".original")
    try expect(attempt(valid).count == 0 && review.find(activity: idle, now: later).items.isEmpty, "swapped root")
    try expect(ArchiveReview(.logs, selection: logs, days: 30, locations: locations) == nil, "cannot choose linked folder")

    let project = base + "/" + ArchiveReview.Source.xcode.relative + "/Example-" + String(repeating: "a", count: 28)
    let intermediate = project + "/Build/Intermediates.noindex/Example.build/App.o"
    let gradle = base + "/" + ArchiveReview.Source.gradle.relative + "/org.example/sample/1.0/"
    let jar = gradle + String(repeating: "a", count: 40) + "/sample-1.0.jar"
    let code = base + "/" + ArchiveReview.Source.code.relative
    let installer = code + "/example.editor-1.0.2-darwin-arm64"
    for path in [intermediate, project + "/Build/Products/App.o", project + "/Build/Intermediates.noindex/source.swift",
                 jar, gradle + "notes/sample-1.0.jar", installer, code + "/notes.txt", code + "/active.json"] {
        try file(path)
    }
    for (source, expected, busy) in [(ArchiveReview.Source.xcode, intermediate, "xcode"), (.gradle, jar, "gradle"), (.code, installer, "code")] {
        let check = try selected(source)
        let candidates = check.find(activity: idle, now: later)
        try expect(candidates.items.map(\.path) == [expected], source.rawValue + " allowlist")
        try expect(check.find(activity: Activity(commands: [busy]), now: later).items.isEmpty, source.rawValue + " active")
    }
    print("Older files passed \(checks) checks")
}

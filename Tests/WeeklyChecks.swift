import Darwin
import Foundation

func runWeeklyChecks() throws {
    let now = Date(), later = now.addingTimeInterval(95 * 86400)
    let home = URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
        .appendingPathComponent("SyntheticWeek-" + UUID().uuidString)
    let files = FileManager.default
    try files.createDirectory(at:home,withIntermediateDirectories:false)
    defer { try? files.removeItem(at:home) }
    let loc = Locations(home:home.path)
    let root = home.appendingPathComponent(ArchiveReview.Source.bottles.relative)
    let cache = home.appendingPathComponent(ArchiveReview.Source.modules.relative + "/AB1C23DE4")
    let bin = home.appendingPathComponent(".Trash")
    for folder in [root,cache,bin] { try files.createDirectory(at:folder,withIntermediateDirectories:true) }
    let digest = String(repeating:"0",count:64)
    let bottle = root.appendingPathComponent(digest+"--world-12.0.arm64.bottle.tar.gz")
    let pcm = cache.appendingPathComponent("MyApp-AX1B23XCD.pcm")
    let keep = root.appendingPathComponent("notes.txt")
    let notCache = cache.appendingPathComponent("personal.pcm")
    for file in [bottle,pcm,keep,notCache] {try Data(repeating:4,count:25460).write(to:file)}
    try files.createSymbolicLink(at:root.appendingPathComponent(digest+"--link-12.0.bottle.tar.gz"),withDestinationURL:keep)
    let program = Weekly(modules:true,bottles:true,days:60,next:now.addingTimeInterval(Weekly.week))
    let off = Weekly(modules:false,bottles:false,days:60,next:now)
    precondition(!off.valid)
    precondition(!program.due(now,pluggedIn:true))
    precondition(!program.due(later,pluggedIn:false))
    precondition(program.due(later,pluggedIn:true))
    let encoded = try JSONEncoder().encode(program)
    let decoded = try JSONDecoder().decode(Weekly.self,from:encoded)
    precondition(program == decoded && !String(decoding:encoded,as:UTF8.self).contains(home.path))
    precondition(program.inspect([],home:loc,now:now,activity:Activity()).count == 0)
    precondition(program.inspect([],home:loc,now:later,activity:Activity(valid:false)).count == 0)
    precondition(program.inspect([.xcode,.brew],home:loc,now:later,activity:Activity()).count == 0)
    precondition(program.inspect([.xcode],home:loc,now:later,activity:Activity()).count == 1)
    precondition(program.inspect([],home:loc,now:later,activity:Activity()).count == 2)
    var calls = 0
    func simulated(_ url: URL) throws -> URL? {
        precondition(url == pcm || url == bottle)
        calls += 1
        let destination = bin.appendingPathComponent(url.lastPathComponent)
        try files.moveItem(at:url,to:destination)
        return destination
    }
    let dry = program.run([],home:loc,now:later,pluggedIn:false,activity:{Activity()},trash:simulated)
    precondition(dry.count == 0 && calls == 0)
    let failed = program.run([],home:loc,now:later,pluggedIn:true,activity:{Activity()},trash:{ _ in throw TestError("No access") })
    precondition(failed.count == 0 && files.fileExists(atPath:bottle.path))
    let result = program.run([],home:loc,now:later,pluggedIn:true,activity:{Activity()},trash:simulated)
    precondition(calls == 2 && result.count == 2 && !result.failed)
    precondition(files.fileExists(atPath:keep.path) && files.fileExists(atPath:notCache.path))
    print("Weekly opt-in, age, power, exclusions and simulated Trash checks passed.")
}

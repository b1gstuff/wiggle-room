import Foundation
import Darwin

struct TestError: Error, CustomStringConvertible {
    let description: String
    init(_ text: String) { description = text }
}

@main
struct Checks {
    static func main() throws {
        runTrendChecks()
        try runLensChecks()
        try runArchiveChecks()
        try runConsoleChecks()
        try runGoalChecks()
        try runWeeklyChecks()
        let fm = FileManager.default
        let root = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("WiggleRoomTests-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let base = root.path
        let home = base + "/Home", tmp = base + "/tmp"
        let now = Date(), old = now.addingTimeInterval(-21 * 86400)
        var passed = 0
        func check(_ success: Bool, _ why: String) throws {
            if !success { throw TestError(why) }
            passed += 1
        }
        func folder(_ path: String) throws { try fm.createDirectory(atPath: path, withIntermediateDirectories: true) }
        func exists(_ path: String) -> Bool { fm.fileExists(atPath: path) }
        func put(_ path: String, _ byte: UInt8 = 0x41, aged: Bool = false) throws {
            try folder((path as NSString).deletingLastPathComponent)
            try Data(repeating: byte, count: 8192).write(to: URL(fileURLWithPath: path))
            if aged { try fm.setAttributes([.modificationDate: old], ofItemAtPath: path) }
        }
        let pip = home + "/Library/Caches/pip/http-v2/a"
        let npm = home + "/.npm/_cacache/content-v2/sha512/c6"
        let test = home + "/Library/Caches/Codex/Default/Cache/Cache_Data"
        let a = pip + "/" + String(repeating: "a", count: 56) + ".body"
        let b = npm + "/" + String(repeating: "b", count: 124)
        let c = test + "/0123456789abcdef_0"
        let keep = home + "/.codex/sessions/chat.jsonl"
        let git = home + "/Projects/Sample/.git"
        let d = home + "/Downloads"
        let alias = pip + "/abcdef"
        let hard = pip + "/abac"
        let fake = tmp + "/irreplaceable/Build/Intermediates.noindex/notes"
        let temp = tmp + "/job/DerivedData"
        let intermediate = temp + "/Build/Intermediates.noindex/object.o"
        let signed = temp + "/Build/Products/Release.ipa"
        let secret = temp + "/Build/Intermediates.noindex/.env"
        let other = base + "/Other"
        for path in [a,b,c,keep,home + "/.codex/generated_images/final.png",test + "/notes.md",
                     fake,intermediate,signed,secret,temp + "/info.plist",d + "/A.zip",d + "/A (1).zip",
                     d + "/setup.dmg", other + "/a9", git + "/objects/pack/tmp_pack_ABC123"] {
            try put(path, aged: true)
        }
        try put(d + "/different.zip",0x42,aged:true)
        try put(d + "/fresh.pkg")
        try folder(git + "/refs")
        try "ref: refs/heads/main\n".write(toFile:git + "/HEAD",atomically:true,encoding:.utf8)
        try folder(temp + "/ModuleCache.noindex")
        try fm.createSymbolicLink(atPath:alias, withDestinationPath:keep)
        try fm.linkItem(atPath:keep, toPath:hard)
        try fm.createSymbolicLink(atPath:pip + "/nested",withDestinationPath:other)
        let module = home + "/Library/Developer/Xcode/DerivedData/ModuleCache.noindex"
        let build = module + "/example.pcm"
        try put(build, aged: true)
        try put(module + "/unknown.secret", aged: true)
        try put(pip + "/" + String(repeating: "d",count:56))
        let paths = Locations(home:home)
        let scanner = Scanner(locations:paths)
        let idle = Activity()
        let live = Activity(commands:["chatgpt"],openPaths:[b])
        let scan = scanner.scan(activity:live)
        let all = Set(scan.buckets.flatMap { $0.files.map(\.path) })
        try check(all == [a,b,c,build],"only known cache files")
        try check(scan.extras.isEmpty,"reviews are opt in")
        try check(scan.lines(blocked:true).count == 2,"process and open file checks")
        try check(!scan.incomplete, "healthy scan")
        try check(!Files.valid(home + "/../escape"),"invalid path")
        try check(!Files.valid(home + "//file"),"double separator")
        try check(!Files.isDirectory(pip + "/nested",on:paths.device),"directory links")
        try check(Files.entry(alias,device:paths.device) == nil,"leaf links")
        try check(Files.entry(hard,device:paths.device) == nil,"hard links")
        let shut = scanner.scan(activity:Activity(valid:false))
        try check(shut.lines(blocked:false).isEmpty,"activity failure closes cleanup")
        let before = scanner.scan(activity:idle)
        let cleaner = Cleaner(locations:paths)
        let no = cleaner.clean(scan:before, plan:Plan(order:[.pip],source:.local), activity:{Activity(openPaths:[a])})
        try check(no.count == 0 && no.skipped == 1 && exists(a),"newly opened file")
        let unavailable = cleaner.clean(scan:before,plan:Plan(order:[.npm],source:.local),activity:{Activity(valid:false)})
        try check(unavailable.count == 0 && exists(b),"missing activity at execution")
        let blocked = cleaner.clean(scan:scan,plan:Plan(order:[.npm,.codex],source:.local),activity:{idle})
        try check(blocked.count == 0 && exists(c) && exists(b),"blocked files stay blocked in old plan")
        let locked = open(a, O_RDONLY | O_EXLOCK | O_NONBLOCK)
        try check(locked >= 0, "test lock")
        let busy = cleaner.clean(scan:before, plan:Plan(order:[.pip],source:.local),activity:{idle})
        try check(busy.count == 0 && exists(a), "advisory lock protects cache")
        close(locked)
        var stale = before
        stale.checked = old
        try check(cleaner.clean(scan:stale, plan:Plan(order:[.pip],source:.local),activity:{idle}).count == 0 && exists(a),"stale plan")
        try put(a,0x33)
        let replaced = cleaner.clean(scan:before,plan:Plan(order:[.pip],source:.local),activity:{idle})
        try check(replaced.count == 0 && replaced.skipped == 1 && exists(a),"modified since preview")
        try fm.moveItem(atPath:npm,toPath:npm + "-original")
        try fm.createSymbolicLink(atPath:npm,withDestinationPath:npm + "-original")
        let swap = cleaner.clean(scan:before,plan:Plan(order:[.npm],source:.local),activity:{idle})
        try check(swap.count == 0 && exists(b),"ancestor swapped to symbolic link")
        let result = cleaner.clean(scan:before,plan:Plan(order:[.xcode,.codex],source:.local),activity:{idle})
        try check(result.count == 2 && result.skipped == 0 && result.bytes > 0,"approved cleanup")
        try check(!exists(build) && !exists(c),"removed exact entries")
        try check([a,b,keep,fake,intermediate,signed,secret,alias,hard,test + "/notes.md",other + "/a9"].allSatisfy(exists), "protected files")
        let repeatRun = cleaner.clean(scan:before,plan:Plan(order:[.xcode,.codex],source:.local),activity:{idle})
        try check(repeatRun.count == 0 && repeatRun.skipped == 2,"idempotence")
        try check(result.before != nil && result.after != nil,"measured capacity")
        let opt = Locations(home:home,downloads:true)
        let review = Review(locations:opt)
        let found = review.find(activity:idle,now:now.addingTimeInterval(3 * 86400))
        try check(found.items.filter { $0.reason == .installer }.map(\.file.name) == ["setup.dmg"],"only older installers")
        let duplicates = found.items.filter { $0.reason == .duplicate }
        try check(duplicates.count == 1 && duplicates.first?.keep?.name == "A.zip","duplicate requires a hash match")
        try check(duplicates.first?.file.name == "A (1).zip","retains original")
        try check(!found.items.contains { $0.file.path.hasPrefix(git) }, "no project access")
        try check(exists(module + "/unknown.secret"), "unknown files in caches are protected")
        try put(d + "/A.zip",0x44,aged:true)
        try check(review.apply(duplicates,activity:idle).done == 0 && exists(d + "/A (1).zip"),"changed original keeps duplicate")
        try check(review.cloudFiles([a], activity:idle).items.isEmpty,"ordinary file cannot be offloaded")
        try check(review.apply([],activity:idle).done == 0,"no implicit choices")
        try check(FileManager.default.fileExists(atPath:git + "/objects/pack/tmp_pack_ABC123"),"review is read only")
        let request = Plan.Request(ready:scan.lines(blocked:false),busy:scan.lines(blocked:true),free:123456789)
        try check(!request.prompt.contains(base) && !request.prompt.contains("123456789") && !request.prompt.contains("Codex"),"planner gets only broad categories and bands")
        let answer = request.decode(Data(#"{"order":["A1","A0"],"next":"B0"}"#.utf8))
        try check(answer?.order == request.ready.reversed().map(\.kind) && answer?.source == .codex,"valid permutation")
        for bad in [#"{"order":["B0","A0"],"next":"none"}"#,#"{"order":["A0","A0"],"next":"none"}"#,
                    #"{"order":["A1","A0"],"next":"B8"}"#,#"{"order":[],"next":"none"}"#,
                    #"{"order":["A0","A1"],"next":"none","command":"anything"}"#,"any command"] {
            try check(request.decode(Data(bad.utf8)) == nil,"reject invalid model response")
        }
        try check(CodexPlanner.resolve(request,enabled:false).source == .local,"local default")
        let tools = ToolFolders(locations: Locations(home:home, tools: home + "/.npm/_npx"))
        let npx = home + "/.npm/_npx/0123456789abcdef"
        try put(npx + "/package.json",aged:true)
        try put(npx + "/package-lock.json",aged:true)
        try folder(npx + "/node_modules")
        try Data(repeating: 3, count: 1_100_000).write(to:URL(fileURLWithPath:npx + "/node_modules/tool"))
        let later = now.addingTimeInterval(10 * 86400)
        try check(tools.find(activity:idle,now:now).isEmpty,"never suggest fresh npx data")
        let folderItems = tools.find(activity:idle,now:later)
        try check(folderItems.count == 1 && folderItems.first?.reason == .npx,"old npx cache is optional")
        try check(!scanner.areas().contains { $0.root.hasPrefix(npx) },"npx never in permanent cleanup")
        try check(tools.find(activity:Activity(openPaths:[npx + "/node_modules/tool"]),now:later).isEmpty,"active tool protected")
        try put(npx + "/.env")
        try check(tools.find(activity:idle,now:later).isEmpty,"unexpected data protects a folder")
        try check(review.cloudFiles([home], activity:idle).items.isEmpty,"plain folder cannot be offloaded")
        try check(ToolFolders(locations:paths).find(activity:idle,now:later).isEmpty,"no implicit tool review")
        try check(request.wire.valid,"well formed request")
        try check(!Ranking(ready:[.init(group:"command",band:"1-5GB")],busy:[],free:"under10MB").valid,"no injected prompt")
        try check(!Ranking(ready:[],busy:[],free:"1-5GB").valid,"no empty plan")
        try check(Ranking.code("https://example.invalid\nABCD-1234") == nil, "untrusted login URL")
        try check(Ranking.code(Ranking.deviceLink + "\n   \u{1B}[94mABCD-1234\u{1B}[0m") == "ABCD-1234","recognize a device prompt")
        let data = try JSONEncoder().encode(result)
        try check(!String(decoding:data,as:UTF8.self).contains(base),"no paths in the receipt")
        print("Passed \(passed) safety and behavior checks. Only disposable fixtures were changed.")
    }
}

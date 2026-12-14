import Foundation
import Darwin

enum Kind: String, CaseIterable, Sendable, Codable {
    case npm, pip, brew, xcode, codex, chrome, notion, slack, figma, spotify, yarn
    var title: String {
        switch self {
        case .npm: "npm downloads"
        case .pip: "Python downloads"
        case .brew: "Homebrew downloads"
        case .xcode: "Xcode caches"
        case .codex: "Codex browser cache"
        case .chrome: "Chrome cache"
        case .notion: "Notion cache"
        case .slack: "Slack cache"
        case .figma: "Figma cache"
        case .spotify: "Spotify streaming cache"
        case .yarn: "Yarn downloads"
        }
    }

    var symbol: String {
        switch self {
        case .npm, .pip, .brew, .yarn: "shippingbox"
        case .xcode: "hammer"
        case .codex: "terminal"
        case .chrome: "globe"
        case .spotify: "music.note"
        case .notion: "doc.text"
        case .slack: "bubble.left.and.bubble.right"
        case .figma: "paintpalette"
        }
    }

    var impact: String {
        switch self {
        case .npm, .pip, .brew, .yarn: "The next install may download packages again."
        case .xcode: "Xcode rebuilds these files. Your next build may take longer."
        case .spotify: "Spotify may need to stream songs again."
        default: "Cached pages and scripts load again when you use the app."
        }
    }

    var processes: [String] {
        switch self {
        case .npm: ["npm", "npx", "npm exec", "npm install", "npm ci", "npm cache"]
        case .pip: ["pip", "pip3", "pip3.", "python -m pip"]
        case .brew: ["brew", "homebrew"]
        case .xcode: ["com.apple.dt.xcode","xcode", "xcodebuild", "swiftc", "swift-frontend", "clang", "xcbuildservice", "xcbbuildservice"]
        case .codex: ["com.openai.codex","com.openai.chat","codex (", "chatgpt", "codex helper", "codex"]
        case .chrome: ["com.google.chrome","google chrome", "chrome helper"]
        case .notion: ["notion","notion.id"]
        case .slack: ["slack","com.tinyspeck.slackmacgap"]
        case .figma: ["figma","com.figma.desktop"]
        case .spotify: ["spotify","com.spotify.client"]
        case .yarn: ["yarn"]
        }
    }

    var pause: String {
        switch self {
        case .xcode: "Quit Xcode and finish builds"
        case .codex: "Quit ChatGPT and Codex"
        case .chrome: "Quit Chrome"
        case .notion: "Quit Notion"
        case .slack: "Quit Slack"
        case .figma: "Quit Figma"
        case .spotify: "Quit Spotify"
        default: "Finish active installs"
        }
    }

    func active(_ activity: Activity) -> Bool {
        processes.contains { prefix in
            activity.commands.contains { $0 == prefix || $0.hasPrefix(prefix + " ") || (prefix.hasSuffix(".") && $0.hasPrefix(prefix)) }
        }
    }
}

struct Area: Sendable, Hashable {
    let kind: Kind
    let root: String
    let minHours: Int

    func accepts(_ name: String, isFolder: Bool) -> Bool {
        let n = name.lowercased()
        if n == ".git" || n.hasPrefix(".env") || n == "node_modules" || n == "sourcepackages" ||
            n.hasSuffix(".xcarchive") || n.hasSuffix(".xcodeproj") || n.hasSuffix(".git") ||
            n.hasSuffix(".photoslibrary") || n.hasSuffix(".keychain-db") { return false }
        if isFolder { return true }
        switch kind {
        case .brew: return n.count > 66 && n.dropFirst(64).hasPrefix("--") && n.prefix(64).allSatisfy(\.isHexDigit) && !n.hasSuffix(".incomplete")
        case .pip:
            let digest = n.hasSuffix(".body") ? n.dropLast(5) : n[...]
            return digest.count == 56 && digest.allSatisfy(\.isHexDigit)
        case .npm: return [60,124].contains(n.count) && n.allSatisfy(\.isHexDigit)
        case .spotify: return n.hasSuffix(".file") && n.dropLast(5).allSatisfy(\.isHexDigit)
        case .xcode:
            let ext = (n as NSString).pathExtension
            return ["pcm","pch","swiftmodule","swiftdoc","sdkstatcache","modulevalidation","o","dia"].contains(ext)
        case .yarn: return n.hasSuffix(".tgz")
        default:
            return n == "index" || n == "the-real-index" || n == "data_0" || n == "data_1" || n == "data_2" ||
                n == "data_3" || n.count >= 8 && n.hasPrefix("f_") && n.dropFirst(2).allSatisfy(\.isHexDigit) ||
                n.count == 18 && n.prefix(16).allSatisfy(\.isHexDigit) && ["_0","_1","_s"].contains(String(n.suffix(2)))
        }
    }
}

struct Bucket: Sendable {
    let area: Area
    var files: [Entry]
    var block: String?
    var bytes: Int64 { files.reduce(0) { $0 + $1.stamp.allocated } }
}

struct Line: Identifiable, Sendable {
    var id: Kind { kind }
    let kind: Kind
    let bytes: Int64
    let count: Int
    let reason: String?
    let paths: [String]
}

struct Scan: Sendable {
    var buckets: [Bucket] = []
    var checked = Date()
    var incomplete = false
    var activityAvailable = true
    var extras: [Suggestion] = []
    var extraErrors: [String] = []

    func lines(blocked: Bool) -> [Line] {
        let matches = buckets.filter { ($0.block != nil) == blocked }
        return Dictionary(grouping: matches, by: { $0.area.kind }).map { key, items in
            Line(kind: key, bytes: items.reduce(0) { $0 + $1.bytes },
                 count: items.reduce(0) { $0 + $1.files.count },
                 reason: items.first?.block, paths: items.map(\.area.root).sorted())
        }.sorted { $0.bytes > $1.bytes }
    }
}

struct Locations: Sendable {
    static let account: String = {
        guard let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir else { return "" }
        return String(cString: dir)
    }()
    var home = Locations.account
    var downloads = false
    var tools: String? = nil
    var device: dev_t { Files.device(home == Self.account ? NSHomeDirectory() : home) ?? -1 }
}

struct Scanner: Sendable {
    let locations: Locations

    // Keep this list aligned with WiggleRoom.entitlements. Never enumerate the
    // parent of a cache to look for other profiles or project directories.
    func areas() -> [Area] {
        let home = locations.home, device = locations.device, cache = home + "/Library/Caches"
        guard Files.valid(home), home != "/", device != -1 else { return [] }
        var result: [Area] = []
        func add(_ kind: Kind, _ root: String, _ hours: Int = 24) {
            if Files.isDirectory(root, on: device) {
                result.append(Area(kind: kind, root: root, minHours: hours))
            }
        }
        add(.npm, home + "/.npm/_cacache/content-v2/sha512")
        add(.npm, home + "/.npm/_cacache/index-v5")
        add(.pip, cache + "/pip/http-v2")
        add(.pip, cache + "/pip/http")
        add(.brew, cache + "/Homebrew/downloads")
        add(.yarn, cache + "/Yarn/v6/.tmp")
        add(.spotify, cache + "/com.spotify.client/Data", 72)
        func web(_ kind: Kind, _ profile: String) {
            add(kind, profile + "/Cache/Cache_Data", 0)
            for folder in ["js", "wasm"] { add(kind, profile + "/Code Cache/" + folder, 0) }
        }
        web(.codex, cache + "/Codex/Default")
        web(.codex, cache + "/Codex/Default/Partitions/codex-browser-app")
        web(.chrome, cache + "/Google/Chrome/Default")
        let support = home + "/Library/Application Support/"
        web(.notion, support + "Notion")
        web(.notion, support + "Notion/Partitions/notion")
        web(.slack, support + "Slack")
        web(.figma, support + "Figma/DesktopProfile/v44")
        for name in ["ModuleCache.noindex", "SDKExplicitPrecompiledModules", "SDKStatCaches.noindex",
                     "SymbolCache.noindex", "CompilationCache.noindex"] {
            add(.xcode, home + "/Library/Developer/Xcode/DerivedData/" + name, 24)
        }
        return result
    }

    func scan(activity: Activity = .read(), now: Date = Date()) -> Scan {
        var result = Scan()
        result.activityAvailable = activity.valid
        let device = locations.device
        var remaining = 350_000
        for area in areas() {
            if Task.isCancelled { break }
            var bucket = Bucket(area: area, files: [])
            let cutoff = Int(now.timeIntervalSince1970) - area.minHours * 3600
            let root = area.root
            var latest = 0
            func walk(_ path: String, _ depth: Int) {
                guard depth <= 28, remaining > 0 else { result.incomplete = true; return }
                let complete = Files.children(path, on: device) { name, st in
                    guard remaining > 0 else { result.incomplete = true; return }
                    remaining -= 1
                    let dir = st.st_mode & S_IFMT == S_IFDIR
                    guard area.accepts(name, isFolder: dir) else { return }
                    let child = path + "/" + name
                    if dir { walk(child, depth + 1) }
                    else if let stamp = Stamp(st, device: device) {
                        latest = max(latest, stamp.modified)
                        if stamp.allocated > 0 && stamp.modified <= cutoff {
                            bucket.files.append(Entry(path: child, stamp: stamp))
                        }
                    }
                }
                if !complete { result.incomplete = true }
            }
            walk(root, 0)
            if bucket.files.isEmpty { continue }
            if (area.kind == .xcode) && latest > cutoff { continue }
            if !activity.valid { bucket.block = "Couldn’t check running apps" }
            else if area.kind.active(activity) { bucket.block = area.kind.pause }
            else if activity.busy(root) { bucket.block = "Files in use" }
            result.buckets.append(bucket)
        }
        if activity.valid && !Task.isCancelled {
            let review = Review(locations: locations).find(activity: activity, now: now)
            result.extras = review.items
            result.extraErrors = review.errors
        }
        result.checked = Date()
        return result
    }
}

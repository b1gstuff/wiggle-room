import Foundation
import Darwin

// An embedded, private XPC service. A connection has at most one sign-in
// operation. A dropped connection stops any unfinished device login.
final class Server: NSObject, RankingService, @unchecked Sendable {
    private let lock = NSLock()
    private var login: (Process, Pipe)?
    private var banner = Data()
    private var start: TimeInterval = 0

    private func reset() {
        if let (task,_) = login { CodexPlanner.stop(task) }
        banner = Data()
        login = nil
    }
    func close() { lock.withLock { reset() } }

    func perform(_ action: String, data: Data, reply: @escaping (Data) -> Void) {
        reply(lock.withLock { respond(action, data) })
    }

    private func respond(_ action: String, _ data: Data) -> Data {
        guard data.count <= 4096, action.utf8.count <= 12, action == "rank" || data.isEmpty else { return Data() }
        func text(_ s: String) -> Data { Data(s.utf8) }
        switch action {
        case "status":
            guard let (result, _) = CodexPlanner.run(["login","status"], for: 6) else { return text("unavailable") }
            return text(result == 0 ? "connected" : "signedOut")
        case "begin":
            reset()
            login = CodexPlanner.spawn(["login","--device-auth"])
            start = ProcessInfo.processInfo.systemUptime
            return text(login == nil ? "unavailable" : "pending")
        case "poll":
            guard let (task,pipe) = login else { return Data() }
            if !task.isRunning {
                let success = task.terminationStatus == 0
                reset()
                return text(success ? "connected" : "failed")
            }
            guard ProcessInfo.processInfo.systemUptime - start < 300,
                  CodexPlanner.readPipe(pipe, into: &banner) else { reset(); return Data() }
            if let code = Ranking.code(String(decoding: banner, as: UTF8.self)) { return text("code " + code) }
            return text("pending")
        case "cancel":
            reset()
            return text("cancelled")
        case "logout":
            reset()
            guard let (result, _) = CodexPlanner.run(["logout"], for: 6), result == 0 else { return Data() }
            return text("signedOut")
        case "rank":
            guard let request = try? JSONDecoder().decode(Ranking.self, from: data), request.valid,
                  let file = Bundle.main.url(forResource: "Planner", withExtension: "args"),
                  let flags = try? String(contentsOf: file, encoding: .utf8),
                  let (status,_) = CodexPlanner.run(["login","status"], for: 4), status == 0,
                  let (result, answer) = CodexPlanner.run(flags.split(separator:"\n").map(String.init) + [request.prompt], for: 18),
                  result == 0 else { return Data() }
            return answer
        default: return Data()
        }
    }
}

@main final class Listener: NSObject, NSXPCListenerDelegate {
    private let expectedHost: String
    init(_ requirement: String) { self.expectedHost = requirement }

    static func main() {
        let service = NSXPCListener.service()
        let app = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard let dir = getpwuid(getuid())?.pointee.pw_dir,
              app.path == String(cString: dir) + "/Applications/Wiggle Room.app" else { exit(1) }
        guard let requirement = Peer.requirement(app, id: "local.wiggleroom.StorageMenu") else { exit(1) }
        let delegate = Listener(requirement)
        service.delegate = delegate
        withExtendedLifetime(delegate) { service.resume() }
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard connection.effectiveUserIdentifier == getuid() else { return false }
        connection.setCodeSigningRequirement(expectedHost)
        let server = Server()
        connection.exportedInterface = NSXPCInterface(with: RankingService.self)
        connection.exportedObject = server
        connection.invalidationHandler = { server.close() }
        connection.resume()
        return true
    }
}

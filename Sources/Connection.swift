import Foundation

final class Link: @unchecked Sendable {
    private let connection: NSXPCConnection
    init?() {
        let service = Bundle.main.bundleURL.appendingPathComponent("Contents/XPCServices/local.wiggleroom.StorageMenu.Planner.xpc")
        guard let requirement = Peer.requirement(service, id: Peer.name) else { return nil }
        connection = NSXPCConnection(serviceName: Peer.name)
        connection.setCodeSigningRequirement(requirement)
        connection.remoteObjectInterface = NSXPCInterface(with: RankingService.self)
        connection.resume()
    }
    deinit { connection.invalidate() }

    private final class Result: @unchecked Sendable {
        private let lock = NSLock()
        private let event = DispatchSemaphore(value: 0)
        private var value: Data?
        func finish(_ bytes: Data) {
            lock.withLock {
                guard value == nil else { return }
                value = bytes
                event.signal()
            }
        }
        func wait(_ seconds: Double) -> Data {
            guard event.wait(timeout: .now() + seconds) == .success else { return Data() }
            return lock.withLock { value ?? Data() }
        }
    }
    // Called on a worker task only. A silent or disconnected service cannot
    // stall the menu or widen the local selection.
    func send(_ action: String, _ payload: Data = Data(), timeout: Double = 10) -> Data {
        let result = Result()
        guard let proxy = connection.remoteObjectProxyWithErrorHandler({ _ in result.finish(Data()) }) as? RankingService else { return Data() }
        proxy.perform(action, data: payload) { result.finish($0.count <= 4096 ? $0 : Data()) }
        return result.wait(timeout)
    }

    func message(_ action: String) -> String {
        String(decoding: send(action), as: UTF8.self)
    }
}

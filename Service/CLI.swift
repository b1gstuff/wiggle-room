import Foundation
import Security
import Darwin

enum CodexPlanner {
    static let executable = "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"

    static func verified() -> Bool {
        var code: SecStaticCode?, requirement: SecRequirement?
        let rule = #"identifier "codex" and anchor apple generic and certificate leaf[subject.OU] = "2DC432GLL2""#
        let flags = SecCSFlags(rawValue: 0)
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: executable) as CFURL, flags, &code) == errSecSuccess,
              let code, SecRequirementCreateWithString(rule as CFString, flags, &requirement) == errSecSuccess,
              let requirement else { return false }
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }

    // Fail closed rather than use the user's regular CLI profile if this is
    // accidentally run without the XPC service's own sandbox container.
    static var base: String? {
        let home = NSHomeDirectory()
        guard home.hasSuffix("/Library/Containers/" + Peer.name + "/Data") else { return nil }
        return home + "/Library/Application Support/Wiggle Room"
    }

    static func spawn(_ arguments: [String]) -> (Process, Pipe)? {
        guard let base, verified() else { return nil }
        let profile = base + "/Account", cwd = base + "/Empty", tmp = base + "/Temp"
        for folder in [base, profile, cwd, tmp] {
            do {
                try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
            } catch { return nil }
            let fd = open(folder, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_DIRECTORY)
            guard fd >= 0 else { return nil }
            defer { close(fd) }
            var st = stat()
            guard fstat(fd, &st) == 0, st.st_uid == getuid(), st.st_mode & 0o077 == 0 else { return nil }
        }
        let task = Process(), pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: executable)
        task.currentDirectoryURL = URL(fileURLWithPath: cwd)
        task.environment = ["HOME":base, "TMPDIR":tmp + "/", "CODEX_HOME":profile,
                            "LANG":"en_US.UTF-8", "PATH":"/usr/bin:/bin", "NO_COLOR":"1"]
        task.arguments = ["--no-daemon","-c","forced_login_method=\"chatgpt\"",
                          "-c","cli_auth_credentials_store=\"file\"","-c","analytics.enabled=false"] + arguments
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return nil }
        let fd = pipe.fileHandleForReading.fileDescriptor
        guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { stop(task); return nil }
        return (task, pipe)
    }

    static func stop(_ task: Process) {
        if task.isRunning {
            task.terminate()
            Thread.sleep(forTimeInterval: 0.15)
            if task.isRunning { kill(task.processIdentifier, SIGKILL) }
        }
    }

    static func readPipe(_ pipe: Pipe, into data: inout Data) -> Bool {
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = read(pipe.fileHandleForReading.fileDescriptor, &buffer, buffer.count)
            if count == 0 { return true }
            if count < 0 { return errno == EAGAIN || errno == EINTR }
            guard data.count + count <= 4096 else { return false }
            data.append(contentsOf: buffer.prefix(count))
        }
    }

    static func run(_ arguments: [String], for seconds: TimeInterval) -> (Int32, Data)? {
        guard let (task,pipe) = spawn(arguments) else { return nil }
        var result = Data()
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        while task.isRunning {
            guard ProcessInfo.processInfo.systemUptime < deadline, readPipe(pipe, into: &result) else {
                stop(task)
                return nil
            }
            Thread.sleep(forTimeInterval: 0.08)
        }
        guard readPipe(pipe, into: &result) else { return nil }
        return (task.terminationStatus, result)
    }
}

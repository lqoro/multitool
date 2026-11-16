import Foundation

public struct ProcessResult: Sendable {
    public let status: Int32
    public let stdout: String
    public let stderr: String
    public var succeeded: Bool { status == 0 }
    /// Last few non-empty stderr lines, for error messages.
    public var errorTail: String {
        let lines = (stderr.isEmpty ? stdout : stderr).split(whereSeparator: \.isNewline)
        return lines.suffix(4).joined(separator: "\n")
    }
}

/// Runs command-line tools. Never goes through a shell, so arguments need no quoting.
public enum Shell {
    public static let searchPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

    /// Absolute path of an executable on the search path, or nil.
    public static func which(_ name: String) -> String? {
        for dir in searchPath.split(separator: ":") {
            let path = "\(dir)/\(name)"
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }
        return nil
    }

    /// Runs `executable` (absolute path) and waits. `onOutput` gets each line of stdout and stderr as it
    /// arrives (split on \n and \r, so progress lines work). Cancelling the task terminates the process
    /// (its whole process group: SIGTERM, then SIGKILL after a few seconds) and throws `CancellationError`,
    /// unless the process had already exited successfully, in which case the result is returned and the
    /// caller decides. A non-zero exit does NOT throw; check `status`.
    @discardableResult
    public static func run(
        _ executable: String,
        _ args: [String] = [],
        input: Data? = nil,
        environment: [String: String] = [:],
        currentDirectory: URL? = nil,
        onOutput: (@Sendable (String) -> Void)? = nil
    ) async throws -> ProcessResult {
        try Task.checkCancellation()
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = searchPath
        environment.forEach { env[$0] = $1 }

        let out = LineCollector(onOutput), err = LineCollector(onOutput)
        let live = LiveProcess()
        let name = URL(fileURLWithPath: executable).lastPathComponent

        let status: Int32 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int32, Error>) in
                do {
                    try launch(executable, args, env: env, cwd: currentDirectory?.path, input: input,
                               live: live, out: out, err: err) { continuation.resume(returning: $0) }
                } catch let error as LaunchError {
                    continuation.resume(throwing: ToolError("Could not start \(name): \(error.message)"))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            live.cancel()
        }
        // A late cancel must not discard a run that already succeeded.
        if status != 0, live.wasCancelled || Task.isCancelled { throw CancellationError() }
        return ProcessResult(status: status, stdout: out.text, stderr: err.text)
    }

    /// Asks every live child process to stop (SIGTERM to its group, SIGKILL after ~3 s). For app quit.
    public static func terminateAll() {
        for live in registry.all { live.cancel() }
    }

    /// True while any process started by `run` is still alive.
    public static var hasLiveProcesses: Bool { !registry.all.isEmpty }

    private static let registry = LiveRegistry()
    /// Grace period between SIGTERM and SIGKILL.
    static let killGrace: TimeInterval = 3
    /// How long to keep draining the pipes after the child exits (a grandchild may hold them open).
    static let drainDeadline: TimeInterval = 0.5

    private struct LaunchError: Error { let message: String }

    /// Spawns in its own process group with posix_spawn (Foundation's Process cannot do that), wires up
    /// the pipes and calls `finish` exactly once with the exit status.
    private static func launch(
        _ executable: String, _ args: [String], env: [String: String], cwd: String?, input: Data?,
        live: LiveProcess, out: LineCollector, err: LineCollector, finish: @escaping @Sendable (Int32) -> Void
    ) throws {
        var outFDs: [Int32] = [0, 0], errFDs: [Int32] = [0, 0], inFDs: [Int32] = [-1, -1]
        guard pipe(&outFDs) == 0 else { throw LaunchError(message: String(cString: strerror(errno))) }
        guard pipe(&errFDs) == 0 else {
            close(outFDs[0]); close(outFDs[1])
            throw LaunchError(message: String(cString: strerror(errno)))
        }
        if input != nil, pipe(&inFDs) != 0 {
            [outFDs, errFDs].forEach { close($0[0]); close($0[1]) }
            throw LaunchError(message: String(cString: strerror(errno)))
        }
        // Keep our ends out of any other child, and make stdin writes fail with EPIPE instead of SIGPIPE.
        for fd in outFDs + errFDs + inFDs where fd >= 0 { _ = fcntl(fd, F_SETFD, FD_CLOEXEC) }
        if inFDs[1] >= 0 { _ = fcntl(inFDs[1], F_SETNOSIGPIPE, 1) }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        if inFDs[0] >= 0 {
            posix_spawn_file_actions_adddup2(&actions, inFDs[0], 0)
        } else {
            posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        }
        posix_spawn_file_actions_adddup2(&actions, outFDs[1], 1)
        posix_spawn_file_actions_adddup2(&actions, errFDs[1], 2)
        if let cwd { posix_spawn_file_actions_addchdir_np(&actions, cwd) }

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // Own process group (pgid == pid) so cancel can reach grandchildren; close every other fd.
        // Also reset signal dispositions and the mask, which posix_spawn would otherwise inherit.
        var none = sigset_t(), all = sigset_t()
        sigemptyset(&none); sigfillset(&all)
        posix_spawnattr_setsigmask(&attributes, &none)
        posix_spawnattr_setsigdefault(&attributes, &all)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF))
        posix_spawnattr_setpgroup(&attributes, 0)

        let argv: [UnsafeMutablePointer<CChar>?] = ([executable] + args).map { strdup($0) } + [nil]
        let envp: [UnsafeMutablePointer<CChar>?] = env.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { argv.forEach { free($0) }; envp.forEach { free($0) } }

        // Hold the lock across spawn+register so a concurrent cancel either sees the pid or has
        // already marked the process cancelled before we spawn.
        var pid: pid_t = 0
        let spawnResult: Int32 = live.spawn(registry: registry) {
            posix_spawn(&pid, executable, &actions, &attributes, argv, envp)
        } pidProvider: { pid }

        close(outFDs[1]); close(errFDs[1])
        if inFDs[0] >= 0 { close(inFDs[0]) }
        guard spawnResult == 0 else {
            close(outFDs[0]); close(errFDs[0])
            if inFDs[1] >= 0 { close(inFDs[1]) }
            if spawnResult == ECANCELED { throw CancellationError() }
            throw LaunchError(message: String(cString: strerror(spawnResult)))
        }

        if let input, inFDs[1] >= 0 {
            let fd = inFDs[1]
            DispatchQueue.global().async {
                input.withUnsafeBytes { raw in
                    var offset = 0
                    while offset < raw.count {
                        let n = write(fd, raw.baseAddress! + offset, raw.count - offset)
                        if n < 0 { if errno == EINTR { continue }; break }   // EPIPE: child closed stdin early
                        offset += n
                    }
                }
                close(fd)
            }
        }

        // Drain via readability handlers until EOF.
        let drained = DispatchGroup()
        let readers = [(outFDs[0], out), (errFDs[0], err)].map { fd, collector -> DispatchSourceRead in
            drained.enter()
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .global())
            source.setEventHandler {
                var buffer = [UInt8](repeating: 0, count: 65536)
                let n = read(fd, &buffer, buffer.count)
                if n > 0 { collector.append(Data(buffer[0..<n])) }
                else if n == 0 || (errno != EINTR && errno != EAGAIN) { source.cancel() }
            }
            source.setCancelHandler { drained.leave() }
            source.resume()
            return source
        }

        DispatchQueue.global().async {
            var raw: Int32 = 0
            while waitpid(pid, &raw, 0) < 0, errno == EINTR {}
            live.markExited(registry: registry)
            // A grandchild may keep the pipes open; do not wait for EOF forever.
            if drained.wait(timeout: .now() + drainDeadline) == .timedOut { readers.forEach { $0.cancel() } }
            drained.wait()   // cancel handlers are prompt
            close(outFDs[0]); close(errFDs[0])
            out.flush(); err.flush()
            // Exit code, or the signal number if killed (matches Process.terminationStatus).
            let code: Int32 = (raw & 0x7f) == 0 ? (raw >> 8) & 0xff : raw & 0x7f
            finish(code)
        }
    }

    /// Like `run`, but throws `ToolError` with the tail of stderr on a non-zero exit.
    @discardableResult
    public static func runChecked(_ executable: String, _ args: [String] = [], input: Data? = nil) async throws -> ProcessResult {
        let result = try await run(executable, args, input: input)
        guard result.succeeded else {
            throw ToolError(result.errorTail.isEmpty ? "\(URL(fileURLWithPath: executable).lastPathComponent) failed (exit \(result.status))" : result.errorTail)
        }
        return result
    }
}

private final class LineCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private var pending = Data()
    private let onLine: (@Sendable (String) -> Void)?

    init(_ onLine: (@Sendable (String) -> Void)?) { self.onLine = onLine }

    var text: String {
        lock.lock(); defer { lock.unlock() }
        return String(decoding: data, as: UTF8.self)
    }

    func append(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        // Lines are delivered while holding the lock so they arrive in order even when the
        // reader callback and the final drain overlap.
        lock.lock()
        defer { lock.unlock() }
        data.append(chunk)
        if let onLine {
            pending.append(chunk)
            while let index = pending.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
                let line = pending[pending.startIndex..<index]
                if !line.isEmpty { onLine(String(decoding: line, as: UTF8.self)) }
                pending.removeSubrange(pending.startIndex...index)
            }
        }
    }

    func flush() {
        lock.lock()
        defer { lock.unlock() }
        if !pending.isEmpty { onLine?(String(decoding: pending, as: UTF8.self)) }
        pending = Data()
    }
}

/// One child process: lock-protected pid and cancel state.
private final class LiveProcess: @unchecked Sendable {
    private let lock = NSLock()
    private var pid: pid_t = 0
    private var exited = false
    private var cancelled = false

    var wasCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }

    /// Runs `body` (posix_spawn) unless already cancelled. Registers on success and signals at once if a
    /// cancel arrived first, so cancelling around process start can never leave the child running.
    func spawn(registry: LiveRegistry, _ body: () -> Int32, pidProvider: () -> pid_t) -> Int32 {
        lock.lock(); defer { lock.unlock() }
        if cancelled { return ECANCELED }
        let result = body()
        guard result == 0 else { return result }
        pid = pidProvider()
        registry.add(self)
        return 0
    }

    func markExited(registry: LiveRegistry) {
        lock.lock()
        exited = true
        let group = cancelled ? pid : 0
        lock.unlock()
        registry.remove(self)
        // Anything the cancelled child left behind in its group goes too.
        if group > 0 { kill(-group, SIGKILL) }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let target = (pid > 0 && !exited) ? pid : 0
        lock.unlock()
        guard target > 0 else { return }
        kill(-target, SIGTERM)
        DispatchQueue.global().asyncAfter(deadline: .now() + Shell.killGrace) { [self] in
            lock.lock(); let stillRunning = !exited; lock.unlock()
            if stillRunning { kill(-target, SIGKILL) }
        }
    }
}

private final class LiveRegistry: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [ObjectIdentifier: LiveProcess] = [:]
    var all: [LiveProcess] { lock.lock(); defer { lock.unlock() }; return Array(items.values) }
    func add(_ p: LiveProcess) { lock.lock(); items[ObjectIdentifier(p)] = p; lock.unlock() }
    func remove(_ p: LiveProcess) { lock.lock(); items[ObjectIdentifier(p)] = nil; lock.unlock() }
}

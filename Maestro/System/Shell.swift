import Darwin
import Foundation

/// Runs a program and collects its output. stdout and stderr are drained at the same time (a full 64 KB pipe
/// would otherwise block the child forever), stdin is /dev/null, and the process is terminated (then killed)
/// when it runs longer than `timeout`. The child starts in its own process group, so a timeout stops what it
/// started too (a login shell's children, git's helpers). Blocking: call it off the main thread.
enum Shell {
    struct Result {
        var status: Int32
        var out: String
        var err: String
        /// The process was stopped because it ran longer than the timeout.
        var timedOut = false
    }

    /// `executable`: an absolute path. `env`: the whole environment (nil: the app's).
    static func run(executable: String, args: [String], env: [String: String]? = nil, cwd: String? = nil,
                    timeout: TimeInterval = 30) -> Result {
        let out = Pipe(), err = Pipe()
        var actions: posix_spawn_file_actions_t?
        var attrs: posix_spawnattr_t?
        posix_spawn_file_actions_init(&actions)
        posix_spawnattr_init(&attrs)
        defer {
            posix_spawn_file_actions_destroy(&actions)
            posix_spawnattr_destroy(&attrs)
        }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, out.fileHandleForWriting.fileDescriptor, 1)
        posix_spawn_file_actions_adddup2(&actions, err.fileHandleForWriting.fileDescriptor, 2)
        if let cwd { posix_spawn_file_actions_addchdir_np(&actions, cwd) }
        // Own process group (killed as a whole on timeout); no other descriptor of the app leaks into the child.
        posix_spawnattr_setflags(&attrs, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT))
        posix_spawnattr_setpgroup(&attrs, 0)

        let argv = ([executable] + args).map { strdup($0) } + [nil]
        let environment = (env ?? ProcessInfo.processInfo.environment).map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            argv.forEach { free($0) }
            environment.forEach { free($0) }
        }
        var pid: pid_t = 0
        let spawned = posix_spawn(&pid, executable, &actions, &attrs, argv, environment)
        // The parent's copies of the write ends: closed, so the readers see the end when the child exits.
        try? out.fileHandleForWriting.close()
        try? err.fileHandleForWriting.close()
        guard spawned == 0 else {
            return Result(status: -1, out: "", err: String(cString: strerror(spawned)))
        }

        // The caller waits on these threads: same priority as the caller (no priority inversion).
        let qos = DispatchQoS.QoSClass(rawValue: qos_class_self()) ?? .default
        let group = DispatchGroup()
        let collected = Collected()
        for (pipe, isOut) in [(out, true), (err, false)] {
            group.enter()
            DispatchQueue.global(qos: qos).async {
                // Kept as it comes: a daemon started by a hook can hold the pipe open long after the program ended.
                let handle = pipe.fileHandleForReading
                var buffer = [UInt8](repeating: 0, count: 65536)
                while true {
                    let n = read(handle.fileDescriptor, &buffer, buffer.count)
                    if n > 0 { collected.add(buffer[..<n], isOut: isOut) }
                    else if n == 0 || errno != EINTR { break }
                }
                try? handle.close()
                group.leave()
            }
        }
        let child = pid
        let exited = DispatchSemaphore(value: 0)
        let waitStatus = Collected.Status()
        DispatchQueue.global(qos: qos).async {
            var status: Int32 = 0
            while waitpid(child, &status, 0) == -1 && errno == EINTR {}
            waitStatus.set(status)
            exited.signal()
        }

        var timedOut = false
        if exited.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            Log.processes.notice("\((executable as NSString).lastPathComponent, privacy: .public) stopped after \(Int(timeout)) s")
            kill(-pid, SIGTERM)
            if exited.wait(timeout: .now() + 2) == .timedOut {
                kill(-pid, SIGKILL)
                exited.wait()
            }
        }
        // A process that left the group and kept the pipes open must not hang us: give the readers a moment.
        _ = group.wait(timeout: .now() + (timedOut ? 1 : 2))
        let (o, e) = collected.get()
        var result = Result(status: Self.exitStatus(waitStatus.get()), out: String(decoding: o, as: UTF8.self),
                            err: String(decoding: e, as: UTF8.self), timedOut: timedOut)
        if timedOut {
            result.err += (result.err.isEmpty ? "" : "\n") + "Stopped after \(Int(timeout)) s (no answer)."
        }
        return result
    }

    /// Like `Process.terminationStatus`: the exit code, or the signal that ended the process.
    static func exitStatus(_ status: Int32) -> Int32 {
        let signal = status & 0x7f
        return signal == 0 ? (status >> 8) & 0xff : signal
    }

    /// Output read by the two reader threads.
    private final class Collected: @unchecked Sendable {
        private let lock = NSLock()
        private var out = Data(), err = Data()
        func add(_ d: ArraySlice<UInt8>, isOut: Bool) { lock.withLock { if isOut { out.append(contentsOf: d) } else { err.append(contentsOf: d) } } }
        func get() -> (Data, Data) { lock.withLock { (out, err) } }

        final class Status: @unchecked Sendable {
            private let lock = NSLock()
            private var value: Int32 = 0
            func set(_ v: Int32) { lock.withLock { value = v } }
            func get() -> Int32 { lock.withLock { value } }
        }
    }
}

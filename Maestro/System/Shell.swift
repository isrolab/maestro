import Foundation

/// Runs a program and collects its output. stdout and stderr are drained at the same time (a full 64 KB pipe
/// would otherwise block the child forever), stdin is /dev/null, and the process is terminated (then killed)
/// when it runs longer than `timeout`. Blocking: call it off the main thread.
enum Shell {
    struct Result {
        var status: Int32
        var out: String
        var err: String
        /// The process was stopped because it ran longer than the timeout.
        var timedOut = false
    }

    static func run(executable: String, args: [String], env: [String: String]? = nil, cwd: String? = nil,
                    timeout: TimeInterval = 30) -> Result {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = args
        if let env { p.environment = env }
        if let cwd { p.currentDirectoryURL = URL(fileURLWithPath: cwd) }
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice

        let group = DispatchGroup()
        let collected = Collected()
        let exited = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in exited.signal() }
        do { try p.run() } catch { return Result(status: -1, out: "", err: error.localizedDescription) }

        for (pipe, isOut) in [(out, true), (err, false)] {
            group.enter()
            DispatchQueue.global(qos: .utility).async {
                collected.set(pipe.fileHandleForReading.readDataToEndOfFile(), isOut: isOut)
                group.leave()
            }
        }

        var timedOut = false
        if exited.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            p.terminate()
            if exited.wait(timeout: .now() + 2) == .timedOut {
                kill(p.processIdentifier, SIGKILL)
                exited.wait()
            }
        }
        // A grandchild that kept the pipes open must not hang us: give the readers a moment, then go on.
        _ = group.wait(timeout: .now() + (timedOut ? 1 : 5))
        let (o, e) = collected.get()
        var result = Result(status: p.terminationStatus, out: String(decoding: o, as: UTF8.self),
                            err: String(decoding: e, as: UTF8.self), timedOut: timedOut)
        if timedOut {
            result.err += (result.err.isEmpty ? "" : "\n") + "Stopped after \(Int(timeout)) s (no answer)."
        }
        return result
    }

    /// Output read by the two reader threads.
    private final class Collected: @unchecked Sendable {
        private let lock = NSLock()
        private var out = Data(), err = Data()
        func set(_ d: Data, isOut: Bool) { lock.withLock { if isOut { out = d } else { err = d } } }
        func get() -> (Data, Data) { lock.withLock { (out, err) } }
    }
}

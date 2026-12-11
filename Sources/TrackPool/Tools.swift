import Foundation

/// Finds command-line tools. Apps launched from Finder don't get Homebrew's PATH, so we look in the usual places.
enum Tools {
    static let searchDirs = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]

    static func find(_ name: String) -> String? {
        for dir in searchDirs {
            let p = "\(dir)/\(name)"
            if FileManager.default.isExecutableFile(atPath: p) { return p }
        }
        return nil
    }

    static var ffmpeg: String? { find("ffmpeg") }
    static var ffprobe: String? { find("ffprobe") }
    static var rsync: String? { find("rsync") }

    struct Result: Sendable {
        var status: Int32
        var stdout: Data
        var stderr: String
    }

    /// Runs a process and waits for it without blocking a thread.
    static func run(_ exe: String, _ args: [String],
                    onStderrLine: (@Sendable (String) -> Void)? = nil) async throws -> Result {
        try await withCheckedThrowingContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: exe)
            p.arguments = args
            var env = ProcessInfo.processInfo.environment
            env["PATH"] = (searchDirs + [env["PATH"] ?? ""]).joined(separator: ":")
            p.environment = env
            p.standardInput = FileHandle.nullDevice

            let outPipe = Pipe(), errPipe = Pipe()
            p.standardOutput = outPipe
            p.standardError = errPipe

            let collector = OutputCollector(onLine: onStderrLine)
            outPipe.fileHandleForReading.readabilityHandler = { h in
                let d = h.availableData
                if !d.isEmpty { collector.appendOut(d) }
            }
            errPipe.fileHandleForReading.readabilityHandler = { h in
                let d = h.availableData
                if !d.isEmpty { collector.appendErr(d) }
            }
            p.terminationHandler = { proc in
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                // drain anything left
                collector.appendOut(outPipe.fileHandleForReading.readDataToEndOfFile())
                collector.appendErr(errPipe.fileHandleForReading.readDataToEndOfFile())
                cont.resume(returning: collector.result(status: proc.terminationStatus))
            }
            do { try p.run() } catch { cont.resume(throwing: error) }
        }
    }
}

private final class OutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var out = Data()
    private var err = Data()
    private var lineBuf = ""
    private let onLine: (@Sendable (String) -> Void)?

    init(onLine: (@Sendable (String) -> Void)?) { self.onLine = onLine }

    func appendOut(_ d: Data) { lock.lock(); out.append(d); lock.unlock() }

    func appendErr(_ d: Data) {
        lock.lock()
        err.append(d)
        var lines: [String] = []
        if onLine != nil, let s = String(data: d, encoding: .utf8) {
            lineBuf += s
            // rsync/ffmpeg use \r for progress updates
            let parts = lineBuf.components(separatedBy: CharacterSet(charactersIn: "\r\n"))
            lines = Array(parts.dropLast())
            lineBuf = parts.last ?? ""
        }
        lock.unlock()
        for l in lines where !l.isEmpty { onLine?(l) }
    }

    func result(status: Int32) -> Tools.Result {
        lock.lock(); defer { lock.unlock() }
        return Tools.Result(status: status, stdout: out, stderr: String(data: err, encoding: .utf8) ?? "")
    }
}

import Darwin
import Foundation

enum QuotaCommand {
    /// A one-shot command returns stdout at EOF. A JSONL service returns the first matching response line.
    static func output(
        from cli: URL, arguments: [String], acceptFailureOutput: ((Data) -> Bool)? = nil, timeout: TimeInterval,
        input: Data? = nil, environment: [String: String]? = nil,
        matchingLine: ((Data) -> Bool)? = nil
    ) -> Data? {
        let process = Process()
        let stream = Pipe()
        let exited = DispatchSemaphore(value: 0)
        process.executableURL = cli
        process.arguments = arguments
        if let environment { process.environment = environment }
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.standardError = FileHandle.nullDevice
        process.standardOutput = stream

        // Queue the small, fixed request before launching so that a failed child cannot cause SIGPIPE.
        let requestPipe = input.map { _ in Pipe() }
        if let input, let requestPipe {
            guard input.count <= 512 else { return nil }
            do { try requestPipe.fileHandleForWriting.write(contentsOf: input) } catch { return nil }
            process.standardInput = requestPipe
        } else {
            process.standardInput = FileHandle.nullDevice
        }

        process.terminationHandler = { _ in exited.signal() }
        do { try process.run() } catch { return nil }
        defer {
            try? requestPipe?.fileHandleForWriting.close()
            if process.isRunning {
                // Allow an interactive CLI to shut down normally after stdin closes.
                if exited.wait(timeout: .now() + 0.4) == .timedOut, process.isRunning {
                    process.terminate()
                    if exited.wait(timeout: .now() + 0.5) == .timedOut, process.isRunning {
                        kill(process.processIdentifier, SIGKILL)
                    }
                }
            }
        }

        let deadline = DispatchTime.now() + timeout
        var descriptor = pollfd(fd: stream.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
        var buffer = [UInt8](repeating: 0, count: 8192)
        var pending = Data()
        var totalBytes = 0
        while DispatchTime.now() < deadline {
            let ready = poll(&descriptor, 1, 200)
            if ready == 0 || (ready < 0 && errno == EINTR) { continue }
            guard ready > 0 else { return nil }
            let size = Darwin.read(descriptor.fd, &buffer, buffer.count)
            if size < 0 && errno == EINTR { continue }
            guard size >= 0 else { return nil }
            if size == 0 {
                guard matchingLine == nil, exited.wait(timeout: deadline) == .success else { return nil }
                guard process.terminationStatus == 0 || acceptFailureOutput?(pending) == true else { return nil }
                return pending
            }
            totalBytes += size
            guard totalBytes <= 128 * 1024 else { return nil }
            pending.append(contentsOf: buffer.prefix(size))
            if let matchingLine {
                while let newline = pending.firstIndex(of: 0x0A) {
                    let line = Data(pending[..<newline])
                    pending.removeSubrange(...newline)
                    if matchingLine(line) { return line }
                }
            }
        }
        return nil
    }
}

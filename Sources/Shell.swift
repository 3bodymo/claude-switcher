import Darwin
import Foundation

struct ShellResult: Sendable {
    var status: Int32
    var output: String
    var timedOut: Bool
}

enum Shell {
    static func run(
        executable: String,
        arguments: [String] = [],
        environment: [String: String]? = nil,
        timeout: TimeInterval = 30
    ) -> ShellResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment {
            process.environment = environment
        }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return ShellResult(status: -1, output: error.localizedDescription, timedOut: false)
        }

        let handle = pipe.fileHandleForReading
        let lock = NSLock()
        var collected = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let chunk = handle.readDataToEndOfFile()
            lock.lock()
            collected = chunk
            lock.unlock()
            group.leave()
        }

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }

        var timedOut = false
        if process.isRunning {
            timedOut = true
            process.terminate()
            let killDeadline = Date().addingTimeInterval(1)
            while process.isRunning && Date() < killDeadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
                Thread.sleep(forTimeInterval: 0.1)
            }
        }

        _ = group.wait(timeout: .now() + 2)
        lock.lock()
        let output = String(data: collected, encoding: .utf8) ?? ""
        lock.unlock()
        let status: Int32 = process.isRunning ? -1 : process.terminationStatus
        return ShellResult(status: status, output: output, timedOut: timedOut)
    }
}

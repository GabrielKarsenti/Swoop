import Foundation
import Policy

/// Runs one of macOS's or the person's own command-line tools and waits for what it prints.
enum Command {
  struct Output {
    let status: Int32
    let data: Data
    var text: String { String(decoding: data, as: UTF8.self) }
  }
  /// `input` goes in at once, and stays open until `isDone` says that enough came out.
  static func run(
    _ path: String, _ arguments: [String] = [], input: String? = nil, limit: Double = 20, isDone: (@Sendable (Data) -> Bool)? = nil
  ) async -> Output {
    await withCheckedContinuation { continuation in
      DispatchQueue.global(qos: .utility).async {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: path)
        child.arguments = arguments
        child.currentDirectoryURL = FileManager.default.temporaryDirectory
        child.environment = [
          "HOME": NSHomeDirectory(), "USER": NSUserName(), "TMPDIR": NSTemporaryDirectory(), "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8",
        ]
        let (incoming, outgoing) = (Pipe(), Pipe())
        child.standardInput = input == nil ? FileHandle.nullDevice : incoming
        child.standardOutput = outgoing
        child.standardError = FileHandle.nullDevice
        do { try child.run() } catch { return continuation.resume(returning: Output(status: -1, data: Data())) }
        let late = DispatchWorkItem { if child.isRunning { kill(child.processIdentifier, SIGKILL) } }
        DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: late)
        if let input { try? incoming.fileHandleForWriting.write(contentsOf: Data(input.utf8)) }
        if isDone == nil { try? incoming.fileHandleForWriting.close() }
        var data = Data()
        while case let part = outgoing.fileHandleForReading.availableData, !part.isEmpty {
          data += part
          if isDone?(data) == true { child.terminate() }
        }
        child.waitUntilExit()
        late.cancel()
        continuation.resume(returning: Output(status: child.terminationStatus, data: data))
      }
    }
  }
}

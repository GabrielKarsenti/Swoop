import Foundation
import Network
import Policy
import os

/// Claude, through the user's own signed-in Claude command-line tool. Swoop never sees or
/// stores the sign-in. The tool runs with every one of its abilities off, so it can only
/// send words back, and Swoop decides what to do with them.
final class ClaudeEngine: Thinker, @unchecked Sendable {
  private let model, effort: String
  private let role: Brain.Role
  init(_ model: String, effort: String, _ role: Brain.Role) { (self.model, self.effort, self.role) = (model, effort, role) }
  private let queue = DispatchQueue(label: "local.swoop.claude", qos: .userInitiated)
  private let lock = NSLock()
  private var child: Process?
  private var input: FileHandle?
  private var output: FileHandle?
  private var buffered = Data()
  private var used = false
  private var epoch = 0
  /// The request that got no answer in time, and the one whose answer has begun.
  private var late = -1
  private var speaking = -1
  private var asks = 0
  /// Until then the plan's limit is used up or it can't be reached, whichever of its models was asked.
  private static let resting = OSAllocatedUnfairLock(initialState: 0.0)

  #if LAB
    nonisolated(unsafe) static var tool = installed
  #else
    static let tool = installed
  #endif
  private static let installed: URL? = [
    "/.local/bin/claude", "/.claude/local/claude",
  ].map { NSHomeDirectory() + $0 }.appending(["/opt/homebrew/bin/claude", "/usr/local/bin/claude"])
    .first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }

  var available: Bool {
    Self.tool != nil && Online.isOn && Self.resting.withLock { $0 < ProcessInfo.processInfo.systemUptime }
  }
  func rest(_ seconds: Double) {
    Self.resting.withLock { $0 = ProcessInfo.processInfo.systemUptime + seconds }
  }

  private func start() throws {
    lock.lock()
    defer { lock.unlock() }
    if let child, child.isRunning { return }
    guard let tool = Self.tool else { throw Problem("Install the Claude command-line tool first.") }
    let folder = Worker.root.appendingPathComponent("brain", isDirectory: true)
    try FileManager.default.createDirectory(
      at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let p = Process()
    p.executableURL = tool
    p.currentDirectoryURL = folder
    p.environment = [
      "HOME": NSHomeDirectory(), "USER": NSUserName(), "TMPDIR": NSTemporaryDirectory(),
      "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8",
    ]
    p.arguments = [
      "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
      "--include-partial-messages", "--model", model, "--effort", effort, "--tools", "",
      "--strict-mcp-config", "--setting-sources", "", "--disable-slash-commands",
      "--no-session-persistence", "--system-prompt", role.rules(),
    ]
    let incoming = Pipe()
    let outgoing = Pipe()
    p.standardInput = incoming
    p.standardOutput = outgoing
    p.standardError = FileHandle.nullDevice
    try p.run()
    input = incoming.fileHandleForWriting
    output = outgoing.fileHandleForReading
    buffered.removeAll()
    child = p
  }
  func warm() {
    guard available else { return }
    queue.async { try? self.start() }
  }
  func fresh() {
    guard lock.withLock({ used }) else { return }
    cancel()
    warm()
  }
  func outdate() { lock.withLock { used = true } }
  func cancel() {
    lock.lock()
    epoch += 1
    let p = child
    child = nil
    used = false
    lock.unlock()
    if let p, p.isRunning { p.terminate() }
  }
  deinit { cancel() }

  private struct Event: Decodable {
    struct Stream: Decodable {
      struct Delta: Decodable {
        let type: String?
        let text: String?
      }
      let type: String?
      let delta: Delta?
    }
    let type: String
    let event: Stream?
    let result: String?
    let is_error: Bool?
  }
  func ask(_ text: String, image: Data?, others: [(name: String, jpeg: Data)], arriving: @escaping @Sendable (String) -> Void)
    async throws -> String
  {
    let (version, ticket) = lock.withLock {
      used = true
      asks += 1
      return (epoch, asks)
    }
    func words(_ text: String) -> [String: Any] { ["type": "text", "text": text] }
    func picture(_ data: Data) -> [String: Any] {
      ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": data.base64EncodedString()]]
    }
    var content = [[String: Any]]()
    for other in others { content += [words(other.name + ":"), picture(other.jpeg)] }
    if let image { content += [words("THE PICTURE, of the window in front:"), picture(image)] }
    content.append(words(text))
    var data = try JSONSerialization.data(withJSONObject: [
      "type": "user", "message": ["role": "user", "content": content],
    ])
    data.append(10)
    let message = data
    // Without a connection the tool keeps retrying for minutes. The first words normally
    // take one second, so stop waiting early and let this Mac carry on alone.
    let limit = Task {
      try await Task.sleep(for: .seconds(!others.isEmpty ? 25 : image == nil ? 10 : 15))
      if !self.lock.withLock({ self.speaking == ticket }) { return self.giveUp(version, ticket) }
      try await Task.sleep(for: .seconds(45))
      self.giveUp(version, ticket)
    }
    defer { limit.cancel() }
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        queue.async { [self] in
          do {
            guard lock.withLock({ epoch == version }) else { throw stopped(ticket) }
            try start()
            guard let input, let output else { throw Problem("Claude isn’t available.") }
            try input.write(contentsOf: message)
            var reply = ""
            var isHere = false
            while true {
              while let i = buffered.firstIndex(of: 10) {
                let line = Data(buffered[..<i])
                buffered.removeSubrange(...i)
                guard let event = try? JSONDecoder().decode(Event.self, from: line) else { continue }
                // Its thinking counts as well. Without a connection none of this comes.
                if event.type == "stream_event", !isHere {
                  isHere = true
                  lock.withLock { speaking = ticket }
                }
                if event.type == "stream_event", let part = event.event?.delta?.text {
                  reply += part
                  arriving(reply)
                } else if event.type == "result" {
                  if event.is_error == true { throw trouble(event.result ?? "") }
                  continuation.resume(returning: event.result ?? reply)
                  return
                }
              }
              let bytes = output.availableData
              guard !bytes.isEmpty, buffered.count < 32_000_000 else {
                guard lock.withLock({ epoch == version }) else { throw stopped(ticket) }
                rest(60)
                throw Problem("Claude stopped answering. I’ll do without it for a minute.")
              }
              buffered.append(bytes)
            }
          } catch { continuation.resume(throwing: error) }
        }
      }
    } onCancel: { cancel() }
  }
  private func giveUp(_ version: Int, _ ticket: Int) {
    guard lock.withLock({ epoch == version }) else { return }
    lock.withLock { late = ticket }
    rest(60)
    cancel()
  }
  private func stopped(_ ticket: Int) -> Error {
    guard lock.withLock({ late == ticket }) else { return CancellationError() }
    return Problem("Claude is taking too long to answer. I’ll do without it for a minute.")
  }
  private func trouble(_ text: String) -> Problem {
    let said = text.lowercased()
    if said.contains("limit") {
      rest(900)
      return Problem("Your Claude limit is used up for now, so I’m working without it.")
    }
    if said.contains("login") || said.contains("log in") || said.contains("authenticat")
      || said.contains("401")
    {
      rest(600)
      return Problem("Claude is signed out. Open Terminal, run claude and type /login.")
    }
    rest(30)
    return Problem("Claude couldn’t answer: " + text.prefix(120))
  }
}

/// Whether there is a connection at all, so nobody waits for a plan that can't be reached.
enum Online {
  private static let monitor: NWPathMonitor = {
    let monitor = NWPathMonitor()
    monitor.pathUpdateHandler = { path in state.withLock { $0 = path.status != .unsatisfied } }
    monitor.start(queue: .global(qos: .utility))
    return monitor
  }()
  private static let state = OSAllocatedUnfairLock(initialState: true)
  static var isOn: Bool {
    _ = monitor
    return state.withLock { $0 }
  }
}

extension Array {
  fileprivate func appending(_ more: [Element]) -> [Element] { self + more }
}

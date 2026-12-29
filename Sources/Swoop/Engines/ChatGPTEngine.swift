import Foundation
import Policy
import os

/// ChatGPT, through the user's own signed-in Codex tool and its app server. Swoop never sees or stores
/// the sign-in. The tool gets an empty folder, may not change anything and has its abilities off.
final class ChatGPTEngine: Thinker, @unchecked Sendable {
  private let model, effort: String
  private let lock = NSLock()
  private var thread: String?
  private var preparing: Task<String, Error>?
  /// Which run of the server knows the conversation. After a restart it is gone.
  private var home: Int?
  /// Goes up when the conversation ends, so what still comes in for the old one is dropped.
  private var epoch = 0
  private var turn: (id: String?, end: (Result<String, Error>) -> Void)?
  private static let resting = OSAllocatedUnfairLock(initialState: 0.0)
  private let role: Brain.Role
  init(_ model: String, effort: String, _ role: Brain.Role) { (self.model, self.effort, self.role) = (model, effort, role) }

  var available: Bool { CodexServer.tool != nil && Online.isOn && Self.resting.withLock { $0 < ProcessInfo.processInfo.systemUptime } }
  func rest(_ seconds: Double) { Self.resting.withLock { $0 = ProcessInfo.processInfo.systemUptime + seconds } }
  func warm() {
    guard available else { return }
    Task { _ = try? await self.conversation() }
  }
  func fresh() {
    cancel()
    warm()
  }
  func outdate() { lock.withLock { if turn == nil { (thread, preparing, home) = (nil, nil, nil) } } }
  func cancel() {
    let (old, open) = lock.withLock { () -> (String?, (id: String?, end: (Result<String, Error>) -> Void)?) in
      epoch += 1
      defer { (thread, preparing, turn, home) = (nil, nil, nil, nil) }
      return (thread, turn)
    }
    guard let open else { return }
    if let old, let id = open.id { Task { _ = try? await CodexServer.shared.call("turn/interrupt", ["threadId": old, "turnId": id]) } }
    open.end(.failure(CancellationError()))
  }
  deinit { cancel() }

  private func conversation() async throws -> String {
    let now = CodexServer.shared.run
    let task = lock.withLock { () -> Task<String, Error> in
      if let home, home != now { (thread, preparing, self.home) = (nil, nil, nil) }
      if let preparing { return preparing }
      let (model, role) = (model, role)
      let new = Task {
        let reply = try await CodexServer.shared.call(
          "thread/start",
          [
            "model": model, "cwd": CodexServer.folder.path, "ephemeral": true, "sandbox": "read-only", "approvalPolicy": "never",
            "baseInstructions": role.rules(), "developerInstructions": "", "environments": [String](),
          ])
        guard let id = (reply["thread"] as? [String: Any])?["id"] as? String else { throw Problem("ChatGPT didn’t start a conversation.") }
        return id
      }
      preparing = new
      return new
    }
    do {
      let id = try await task.value
      let server = CodexServer.shared.run
      lock.withLock { if preparing == task { (thread, home) = (id, server ?? -1) } }
      return id
    } catch {
      lock.withLock { if preparing == task { preparing = nil } }
      throw error
    }
  }
  func ask(_ text: String, image: Data?, others: [(name: String, jpeg: Data)], arriving: @escaping @Sendable (String) -> Void) async throws -> String {
    let version = lock.withLock { epoch }
    func words(_ text: String) -> [String: Any] { ["type": "text", "text": text] }
    func picture(_ data: Data) -> [String: Any] { ["type": "image", "url": "data:image/jpeg;base64," + data.base64EncodedString()] }
    var input = [[String: Any]]()
    for other in others { input += [words(other.name + ":"), picture(other.jpeg)] }
    if let image { input += [words("THE PICTURE, of the window in front:"), picture(image)] }
    input.append(words(text))
    do {
      let id = try await conversation()
      let content = input
      return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in
          let answer = Answer(continuation)
          guard lock.withLock({
            guard epoch == version else { return false }
            turn = (nil, answer.end)
            return true
          }) else { return answer.end(.failure(CancellationError())) }
          CodexServer.shared.listen(id) { [weak self] method, event in
            switch method {
            case "item/agentMessage/delta": if let so = answer.add(event["delta"] as? String ?? "") { arriving(so) }
            case "turn/started": self?.lock.withLock { self?.turn?.id = (event["turn"] as? [String: Any])?["id"] as? String }
            case "turn/completed":
              let turn = event["turn"] as? [String: Any]
              self?.lock.withLock { self?.turn = nil }
              if turn?["status"] as? String == "failed" {
                answer.end(.failure(Refused(message: (turn?["error"] as? [String: Any])?["message"] as? String ?? "")))
              } else {
                answer.end(.success(answer.text))
              }
            case "error":
              // It would try the same again for a while. A refusal doesn't get better by that.
              let problem = event["error"] as? [String: Any]
              let info = (problem?["codexErrorInfo"] as? [String: Any])?.values.lazy.compactMap { ($0 as? [String: Any])?["httpStatusCode"] as? Int }.first
              if let info, [401, 403, 429].contains(info) { answer.end(.failure(Refused(message: String(info)))) }
            case "gone": answer.end(.failure(Refused(message: "")))
            default: break
            }
          }
          Task {
            do {
              _ = try await CodexServer.shared.call(
                "turn/start", ["threadId": id, "input": content, "model": self.model, "effort": self.effort, "outputSchema": self.role.shape()])
            } catch { answer.end(.failure(error)) }
          }
          Task {
            try? await Task.sleep(for: .seconds(image == nil && others.isEmpty ? 20 : 35))
            if answer.text.isEmpty { return answer.end(.failure(Late())) }
            try? await Task.sleep(for: .seconds(45))
            answer.end(.failure(Late()))
          }
        }
      } onCancel: { cancel() }
    } catch let refused as Refused {
      cancel()
      throw trouble(refused.message)
    } catch let error where error is Late || error is CodexServer.Silent {
      cancel()
      rest(60)
      throw Problem("ChatGPT is taking too long to answer. I’ll do without it for a minute.")
    }
  }
  private struct Refused: Error { let message: String }
  private struct Late: Error {}
  private func trouble(_ text: String) -> Problem {
    let said = text.lowercased()
    if said == "403" {
      rest(600)
      return Problem("ChatGPT turns requests down right now, so I’m working without it for ten minutes.")
    }
    if said.contains("limit") || said == "429" {
      rest(900)
      return Problem("Your ChatGPT limit is used up for now, so I’m working without it.")
    }
    if said.contains("login") || said.contains("log in") || said.contains("unauthorized") || said.contains("401") || said.contains("sign") {
      rest(600)
      return Problem("ChatGPT is signed out. Open a terminal and run codex login.")
    }
    rest(60)
    return Problem(text.isEmpty ? "ChatGPT stopped answering. I’ll do without it for a minute." : "ChatGPT couldn’t answer: " + text.prefix(120))
  }
  /// The reply as it comes in. It ends once, whoever is first.
  private final class Answer: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<String, Error>?
    private var words = ""
    init(_ continuation: CheckedContinuation<String, Error>) { self.continuation = continuation }
    var text: String { lock.withLock { words } }
    func add(_ more: String) -> String? {
      lock.withLock {
        guard continuation != nil, !more.isEmpty else { return nil }
        words += more
        return words
      }
    }
    func end(_ result: Result<String, Error>) {
      lock.withLock { () -> CheckedContinuation<String, Error>? in
        defer { continuation = nil }
        return continuation
      }?.resume(with: result)
    }
  }
}

/// One `codex app-server` for all conversations. It speaks JSON lines.
final class CodexServer: @unchecked Sendable {
  static let shared = CodexServer()
  static let tool: URL? = ["/opt/homebrew/bin/codex", "/usr/local/bin/codex", NSHomeDirectory() + "/.local/bin/codex"]
    .first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
  static let folder = Worker.root.appendingPathComponent("brain/chatgpt", isDirectory: true)
  /// What the tool can do by itself. Swoop only wants its words.
  private static let abilities = [
    "shell_tool", "unified_exec", "apps", "plugins", "hooks", "multi_agent", "browser_use", "browser_use_external", "computer_use", "image_generation",
    "memories", "goals", "tool_suggest",
  ]
  private let queue = DispatchQueue(label: "local.swoop.chatgpt", qos: .userInitiated)
  private let lock = NSLock()
  private var child: Process?
  private var input: FileHandle?
  private var buffered = Data()
  private var count = 0
  private var uses = 0
  private var waiting = [Int: CheckedContinuation<[String: Any], Error>]()
  private var listeners = [String: (String, [String: Any]) -> Void]()

  /// Went up each time it started. Nil while it isn't running.
  private var starts = 0
  var run: Int? { lock.withLock { child?.isRunning == true ? starts : nil } }
  /// It didn't answer a call in time.
  struct Silent: Error {}

  func listen(_ thread: String, _ heard: @escaping (String, [String: Any]) -> Void) { lock.withLock { listeners[thread] = heard } }

  private static let environment = [
    "HOME": NSHomeDirectory(), "USER": NSUserName(), "TMPDIR": NSTemporaryDirectory(),
    "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8",
  ]
  /// The abilities this version of the tool knows. It refuses to start for a name it doesn't.
  private static func known(_ tool: URL) -> [String] {
    let p = Process(), out = Pipe()
    (p.executableURL, p.arguments, p.environment, p.standardOutput, p.standardError) = (tool, ["features", "list"], environment, out, FileHandle.nullDevice)
    guard (try? p.run()) != nil else { return [] }
    DispatchQueue.global().asyncAfter(deadline: .now() + 6) { if p.isRunning { p.terminate() } }
    let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    p.waitUntilExit()
    let names = Set(text.split(separator: "\n").compactMap { $0.split(whereSeparator: \.isWhitespace).first.map(String.init) })
    return abilities.filter(names.contains)
  }
  /// On `queue` only.
  private func start() throws {
    if lock.withLock({ child?.isRunning == true }) { return }
    guard let tool = Self.tool else { throw Problem("Install the Codex command-line tool first.") }
    try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let p = Process(), incoming = Pipe(), outgoing = Pipe()
    p.executableURL = tool
    p.currentDirectoryURL = Self.folder
    p.environment = Self.environment
    p.arguments =
      ["app-server"] + Self.known(tool).flatMap { ["--disable", $0] }
      + ["-c", "web_search=\"disabled\"", "-c", "mcp_servers={}", "-c", "project_doc_max_bytes=0", "-c", "notify=[]"]
    (p.standardInput, p.standardOutput, p.standardError) = (incoming, outgoing, FileHandle.nullDevice)
    try p.run()
    lock.withLock { (child, input, buffered, starts) = (p, incoming.fileHandleForWriting, Data(), starts + 1) }
    outgoing.fileHandleForReading.readabilityHandler = { [weak self] handle in
      let bytes = handle.availableData
      if bytes.isEmpty {
        handle.readabilityHandler = nil
        self?.ended(p)
      } else {
        self?.hear(bytes)
      }
    }
    try send(["id": 0, "method": "initialize", "params": ["clientInfo": ["name": "swoop", "title": "Swoop", "version": "4.0"], "capabilities": ["experimentalApi": true]]])
    try send(["method": "initialized"])
  }
  private func send(_ message: [String: Any]) throws {
    var data = try JSONSerialization.data(withJSONObject: message)
    data.append(10)
    guard let input = lock.withLock({ input }) else { throw Problem("ChatGPT isn’t available.") }
    try input.write(contentsOf: data)
  }
  func call(_ method: String, _ params: [String: Any]) async throws -> [String: Any] {
    try await withCheckedThrowingContinuation { continuation in
      let id = lock.withLock { () -> Int in
        (count, uses) = (count + 1, uses + 1)
        waiting[count] = continuation
        return count
      }
      // An answer itself comes later as events, so each call is short. A server that doesn't react is ended.
      DispatchQueue.global().asyncAfter(deadline: .now() + 15) { [self] in
        guard let late = lock.withLock({ waiting.removeValue(forKey: id) }) else { return }
        late.resume(throwing: Silent())
        lock.withLock { child }?.terminate()
      }
      queue.async { [self] in
        guard lock.withLock({ waiting[id] != nil }) else { return }
        do {
          try start()
          try send(["id": id, "method": method, "params": params])
        } catch { lock.withLock { waiting.removeValue(forKey: id) }?.resume(throwing: error) }
        rest()
      }
    }
  }
  /// It leaves once nobody asked anything for ten minutes.
  private func rest() {
    let mine = lock.withLock { uses }
    queue.asyncAfter(deadline: .now() + 600) { [weak self] in
      guard let self, self.lock.withLock({ self.uses == mine }) else { return }
      self.lock.withLock { self.child }?.terminate()
    }
  }
  private func hear(_ bytes: Data) {
    var lines = [Data]()
    lock.withLock {
      buffered.append(bytes)
      while let i = buffered.firstIndex(of: 10) {
        lines.append(Data(buffered[..<i]))
        buffered.removeSubrange(...i)
      }
    }
    for line in lines {
      guard let message = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { continue }
      if let method = message["method"] as? String {
        if let id = message["id"] {
          // It wants to do something by itself, which it isn't here for.
          queue.async { try? self.send(["id": id, "error": ["code": -32000, "message": "Not allowed"]]) }
        } else if let params = message["params"] as? [String: Any], let thread = params["threadId"] as? String {
          lock.withLock { listeners[thread] }?(method, params)
        }
      } else if let id = message["id"] as? Int, let one = lock.withLock({ waiting.removeValue(forKey: id) }) {
        if let error = message["error"] as? [String: Any] {
          one.resume(throwing: Problem("ChatGPT couldn’t answer: " + String((error["message"] as? String ?? "").prefix(120))))
        } else {
          one.resume(returning: message["result"] as? [String: Any] ?? [:])
        }
      }
    }
  }
  private func ended(_ p: Process) {
    let (calls, open) = lock.withLock { () -> ([CheckedContinuation<[String: Any], Error>], [(String, [String: Any]) -> Void]) in
      guard child === p else { return ([], []) }
      defer { (child, input, waiting, listeners) = (nil, nil, [:], [:]) }
      return (Array(waiting.values), Array(listeners.values))
    }
    for one in calls { one.resume(throwing: Problem("ChatGPT stopped answering.")) }
    for one in open { one("gone", [:]) }
  }
}

import Foundation
import Policy

struct Problem: LocalizedError {
  let message: String
  /// Something Swoop couldn't find or do yet, worth keeping on its list to improve.
  let gap: Bool
  init(_ message: String, gap: Bool = false) {
    self.message = message
    self.gap = gap
  }
  var errorDescription: String? { message }
}

struct Request: Encodable, Sendable {
  var op: String
  var text: String?
  var controls: [Control]?
  var context: String?
  var ocr: String?
  var completed: [String]?
  var lessons: [String]?
  var image: Data?
  var samples: Data?
  var rate: Double?
  var quick: Bool?
  /// Names the speech model should expect.
  var names: [String]?
  /// Get ready to tell voices apart.
  var who: Bool?
  /// A conversation: what the model is told, and what was said so far.
  var system: String?
  var turns: [Turn]?
  /// Whether it may think for a moment before it answers.
  var deep: Bool?
  struct Turn: Encodable, Sendable {
    let role, text: String
  }
}
struct Reply: Decodable, Sendable {
  var id: Int?
  var text: String?
  var point: [Int]?
  var audio: Data?
  var error: String?
  var ms: Int?
  /// How much of the request the model had read before, and how long each part took.
  var detail: String?
  var ended: Bool?
  /// The large speech model is listening. Until it is ready, the small one does.
  var large: Bool?
  /// Whose voice the sentence so far is, and for how many seconds somebody talked.
  var voice: [Float]?
  var seconds: Double?
}

final class Worker: @unchecked Sendable {
  enum Kind {
    case model, voice
    /// Only speaks, so a call can listen at the same time.
    case speech
  }
  let kind: Kind
  /// Which of the local models to run. It is asked each time one starts.
  private let folder: @Sendable (_ op: String, _ running: String?) -> String
  private var running = ""
  /// Requests it is working on, and all of them so far.
  private var waiting = 0
  private var calls = 0
  /// Each request has a number. One is being worked on, and the others wait for their turn.
  private var numbers = 0
  private var open = Set<Int>()
  private var dropped = Set<Int>()
  private var flying: Int?
  private let writing = NSLock()
  private let queue = DispatchQueue(label: "local.swoop.inference", qos: .userInitiated)
  private let lock = NSLock()
  private var child: Process?
  private var epoch = 0
  private var input: FileHandle?
  private var output: FileHandle?
  private var buffered = Data()
  static let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
    "Library/Application Support/Swoop")
  init(_ kind: Kind, folder: @escaping @Sendable (String, String?) -> String = { _, _ in LocalModel.small }) {
    self.kind = kind
    self.folder = folder
  }
  var loaded: Bool { lock.withLock { child?.isRunning == true } }
  func cancel() {
    lock.lock()
    epoch += 1
    let p = child
    child = nil
    lock.unlock()
    if let p, p.isRunning { p.terminate() }
  }
  /// A number for a request, so that one can be stopped and no other.
  func number() -> Int {
    lock.withLock {
      numbers += 1
      open.insert(numbers)
      return numbers
    }
  }
  /// Break off this one answer and keep the model in memory, since loading it again takes a while.
  func halt(_ number: Int) {
    let isFlying = lock.withLock { () -> Bool in
      guard open.contains(number) else { return false }
      // It didn't begin yet, so it never will.
      if flying != number { dropped.insert(number) }
      return flying == number
    }
    guard kind == .model, isFlying else { return }
    DispatchQueue.global().async { [self] in
      // Never in the middle of a request that is still going in.
      writing.withLock {
        guard let input = lock.withLock({ flying == number ? input : nil }) else { return }
        try? input.write(contentsOf: Data("{\"op\":\"stop\"}\n".utf8))
      }
    }
    // One that doesn't listen is ended after all. Loading takes up to 40 seconds. What waits behind it goes on.
    DispatchQueue.global().asyncAfter(deadline: .now() + 60) { [weak self] in
      guard let self else { return }
      self.lock.withLock { () -> Process? in
        guard self.flying == number else { return nil }
        defer { self.child = nil }
        return self.child
      }?.terminate()
    }
  }
  /// The model goes from memory once nobody used it for a while, or sooner when other apps need the room.
  private func expire() {
    guard kind == .model else { return }
    let mine = lock.withLock { calls }
    let isTight = LocalModel.free < 3
    DispatchQueue.global().asyncAfter(deadline: .now() + (isTight ? 60 : 600)) { [weak self] in
      guard let self, self.lock.withLock({ self.calls == mine && self.waiting == 0 }) else { return }
      self.cancel()
    }
  }
  /// End it unless it is in the middle of something.
  func makeRoom() { if lock.withLock({ waiting == 0 }) { cancel() } }
  deinit { cancel() }
  private func start(_ version: Int, _ op: String) throws {
    let now = lock.withLock { child?.isRunning == true ? running : nil }
    let folder = kind == .model ? self.folder(op, now) : ""
    lock.lock()
    defer { lock.unlock() }
    guard version == epoch else { throw CancellationError() }
    if let child, child.isRunning {
      if running == folder { return }
      // The other local model fits better now. Two at once would fill the memory.
      child.end()
      self.child = nil
    }
    running = folder
    let fm = FileManager.default
    guard let resources = Bundle.main.resourceURL, let executable = Bundle.main.executableURL else {
      throw Problem("Missing app resources.")
    }
    let home = fm.homeDirectoryForCurrentUser.path
    let root = Self.root.path
    let py = Self.root.appendingPathComponent("runtime/bin/python")
    let cache = Self.root.appendingPathComponent("scratch")
    try fm.createDirectory(
      at: cache, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    func darwin(_ name: Int32) -> String {
      var path = [CChar](repeating: 0, count: Int(PATH_MAX))
      _ = confstr(name, &path, path.count)
      // The sandbox compares real paths, with /private in front. URL takes that off again, and then macOS
      // could never save a model it had prepared, and spent a minute and 4 GB on it at every start.
      guard let real = realpath(path, nil) else { return String(cString: path) }
      defer { free(real) }
      return String(cString: real)
    }
    let params = [
      "USERHOME": home, "ROOT": root, "BUNDLE": Bundle.main.bundleURL.resolvingSymlinksInPath().path,
      "PYBASE": py.resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
        .path,
      "CACHE": cache.path, "VOICE": home + "/Library/Caches/VoiceWorker",
      "APPCACHE": home + "/Library/Caches/local.swoop.assistant",
      "GRAPH": darwin(_CS_DARWIN_USER_TEMP_DIR) + "/com.apple.MetalPerformanceShadersGraph",
      "TEMP": darwin(_CS_DARWIN_USER_TEMP_DIR) + "/TemporaryItems",
      "METAL": darwin(_CS_DARWIN_USER_CACHE_DIR) + "/com.apple.metal",
    ]
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
    p.currentDirectoryURL = cache
    p.environment = [
      "HOME": cache.path, "TMPDIR": cache.path + "/", "PATH": "/usr/bin:/bin",
      "HF_HUB_OFFLINE": "1", "HF_HUB_DISABLE_TELEMETRY": "1", "TOKENIZERS_PARALLELISM": "false",
      "LANG": "en_US.UTF-8",
    ]
    var args = params.flatMap { ["-D", $0.key + "=" + $0.value] }
    args += ["-f", resources.appendingPathComponent("worker.sb").path]
    switch kind {
    case .voice, .speech:
      args += [
        executable.deletingLastPathComponent().appendingPathComponent("VoiceWorker").path,
        root + "/models",
      ]
      if kind == .speech { args.append("speak") }
    case .model:
      args += [
        py.path, "-IB", resources.appendingPathComponent("infer.py").path, root + "/models/" + folder,
      ]
    }
    p.arguments = args
    let incoming = Pipe()
    let outgoing = Pipe()
    p.standardInput = incoming
    p.standardOutput = outgoing
    p.standardError = FileHandle.nullDevice
    try p.run()
    self.input = incoming.fileHandleForWriting
    self.output = outgoing.fileHandleForReading
    buffered.removeAll()
    self.child = p
  }
  func call(_ request: Request, _ number: Int? = nil) async throws -> Reply {
    let mine = number ?? self.number()
    defer { lock.withLock { _ = (open.remove(mine), dropped.remove(mine)) } }
    // Whoever no longer wants the answer ends their own request and no other.
    return try await withTaskCancellationHandler { try await answer(request, mine) } onCancel: { if kind == .model { halt(mine) } }
  }
  private func answer(_ request: Request, _ mine: Int) async throws -> Reply {
    let version = lock.withLock { epoch }
    try Task.checkCancellation()
    return try await withCheckedThrowingContinuation { continuation in
      queue.async { [self] in
        do {
          if lock.withLock({ dropped.contains(mine) }) { throw CancellationError() }
          try start(version, request.op)
          guard let input, let output else { throw Problem("Worker unavailable.") }
          var data = try JSONEncoder().encode(request)
          data.append(10)
          let message = data
          lock.withLock { (waiting, calls) = (waiting + 1, calls + 1) }
          defer {
            lock.withLock { (waiting, flying) = (waiting - 1, nil) }
            expire()
          }
          try writing.withLock {
            try lock.withLock {
              if dropped.contains(mine) { throw CancellationError() }
              flying = mine
            }
            try input.write(contentsOf: message)
          }
          while true {
            while let i = buffered.firstIndex(of: 10) {
              let line = Data(buffered[..<i])
              buffered.removeSubrange(...i)
              guard line.first == 123 else { continue }
              let result = try JSONDecoder().decode(Reply.self, from: line)
              if result.error == "Stopped." { throw CancellationError() }
              if let error = result.error { throw Problem(error) }
              guard lock.withLock({ epoch == version }) else { throw CancellationError() }
              continuation.resume(returning: result)
              return
            }
            let bytes = output.availableData
            guard !bytes.isEmpty, buffered.count < 16_000_000 else {
              throw Problem(
                "The local \(kind == .model ? "model" : "voice") helper exited. Check the local model files and retry."
              )
            }
            buffered.append(bytes)
          }
        } catch {
          continuation.resume(throwing: error)
        }
      }
    }
  }
}

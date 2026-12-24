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
}
struct Reply: Decodable, Sendable {
  var id: Int?
  var text: String?
  var point: [Int]?
  var audio: Data?
  var error: String?
  var ms: Int?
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
  private let queue = DispatchQueue(label: "local.swoop.inference", qos: .userInitiated)
  private let lock = NSLock()
  private var child: Process?
  private var epoch = 0
  private var input: FileHandle?
  private var output: FileHandle?
  private var buffered = Data()
  static let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
    "Library/Application Support/Swoop")
  init(_ kind: Kind) { self.kind = kind }
  var loaded: Bool { lock.withLock { child?.isRunning == true } }
  func cancel() {
    lock.lock()
    epoch += 1
    let p = child
    child = nil
    lock.unlock()
    if let p, p.isRunning { p.terminate() }
  }
  deinit { cancel() }
  private func start(_ version: Int) throws {
    lock.lock()
    defer { lock.unlock() }
    guard version == epoch else { throw CancellationError() }
    if let child, child.isRunning { return }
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
      return URL(fileURLWithPath: String(cString: path)).resolvingSymlinksInPath().path
    }
    let params = [
      "USERHOME": home, "ROOT": root, "BUNDLE": Bundle.main.bundleURL.path,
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
        py.path, "-IB", resources.appendingPathComponent("infer.py").path, root + "/models/qwen",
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
  func call(_ request: Request) async throws -> Reply {
    let version = lock.withLock { epoch }
    try Task.checkCancellation()
    return try await withCheckedThrowingContinuation { continuation in
      queue.async { [self] in
        do {
          try start(version)
          guard let input, let output else { throw Problem("Worker unavailable.") }
          var data = try JSONEncoder().encode(request)
          data.append(10)
          try input.write(contentsOf: data)
          while true {
            while let i = buffered.firstIndex(of: 10) {
              let line = Data(buffered[..<i])
              buffered.removeSubrange(...i)
              guard line.first == 123 else { continue }
              let result = try JSONDecoder().decode(Reply.self, from: line)
              if let error = result.error { throw Problem(error) }
              guard lock.withLock({ epoch == version }) else { throw CancellationError() }
              continuation.resume(returning: result)
              return
            }
            let bytes = output.availableData
            guard !bytes.isEmpty, buffered.count < 16_000_000 else {
              throw Problem(
                "The \(kind == .model ? "Qwen" : "voice") helper exited. Check the local model files and retry."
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

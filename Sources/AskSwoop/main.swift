import Foundation
import Policy

/// Lets Claude, ChatGPT and other apps that speak MCP hand a request to Swoop. They start this
/// program themselves and talk to it through its input and output. It can do nothing alone: it only
/// passes requests to the running Swoop, which decides.
///   AskSwoop [--at SOCKET]
signal(SIGPIPE, SIG_IGN)

let arguments = CommandLine.arguments
let place =
  arguments.firstIndex(of: "--at").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
  ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Swoop/" + Doorstep.name).path
let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"

/// Writes whole lines, one at a time.
final class Mouth: @unchecked Sendable {
  private let lock = NSLock()
  func say(_ message: [String: Any]) {
    let line = MCP.line(message)
    lock.withLock { FileHandle.standardOutput.write(line) }
  }
}
/// The calls that are still waiting, so they can be cancelled.
final class Waiting: @unchecked Sendable {
  private let lock = NSLock()
  private var calls = Set<String>()
  func begin(_ key: String) { lock.withLock { _ = calls.insert(key) } }
  /// False when it was not waiting anymore, or was cancelled.
  @discardableResult
  func end(_ key: String) -> Bool { lock.withLock { calls.remove(key) != nil } }
  func has(_ key: String) -> Bool { lock.withLock { calls.contains(key) } }
}

func ask(_ errand: Errand) -> Report {
  do { return try Doorstep.ask(errand, at: place) } catch {
    return Report(
      .refused,
      "Swoop isn’t answering. Ask the user to open Swoop on this Mac and turn on “Let Claude and ChatGPT ask Swoop” in its settings, under Doing things for you."
    )
  }
}

/// Apps such as ChatGPT give up on a tool after a minute, so this always answers before that.
let patience = 45.0

func run(_ call: MCP.Call, _ mcp: MCP, _ mouth: Mouth, _ waiting: Waiting) {
  let kind: Errand.Kind
  switch call.tool {
  case .start: kind = .start
  case .check: kind = .look
  case .answer: kind = .answer
  case .stop: kind = .stop
  case .saved: kind = .find
  }
  let start = ProcessInfo.processInfo.systemUptime
  var report = ask(Errand(kind, id: call.errand, text: call.text, app: call.app))
  // Someone who asks again already knows about the yes or the question, so wait for what comes next.
  let known = call.tool == .check ? report : nil
  var (said, count) = ("", 0)
  while let id = report.id, !report.isOver, report.state == .working || report == known,
    ProcessInfo.processInfo.systemUptime - start < patience
  {
    if report.state == .working, report.text != said {
      (said, count) = (report.text, count + 1)
      if let progress = MCP.progress(call, count, said) { mouth.say(progress) }
    }
    Thread.sleep(forTimeInterval: 0.3)
    guard waiting.has(call.key) else {
      // The app gave up on it, so Swoop shouldn't carry on alone.
      _ = ask(Errand(.stop, id: id, app: call.app))
      return
    }
    report = ask(Errand(.look, id: id, app: call.app))
  }
  if waiting.end(call.key) { mouth.say(mcp.answer(call, report)) }
}

var mcp = MCP(version: version)
let mouth = Mouth()
let waiting = Waiting()
while let line = readLine() {
  guard !line.allSatisfy(\.isWhitespace) else { continue }
  switch mcp.read(Data(line.utf8)) {
  case .reply(let message): mouth.say(message)
  case .cancel(let key): waiting.end(key)
  case .nothing: break
  case .run(let call):
    waiting.begin(call.key)
    let mcp = mcp
    Thread.detachNewThread { run(call, mcp, mouth, waiting) }
  }
}

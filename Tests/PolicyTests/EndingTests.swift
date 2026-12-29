import Foundation
import Testing

@testable import Policy

private final class Child: @unchecked Sendable {
  let process = Process()
  /// How long the last step took. Waiting for this test's turn among hundreds of others doesn't count.
  private(set) var took = 0.0
  init(_ script: String) {
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", script]
  }
  /// On a thread of its own, so that no two steps share one.
  func on(_ step: @escaping @Sendable (Process) -> Void) async {
    await withCheckedContinuation { next in
      Thread {
        let start = ProcessInfo.processInfo.systemUptime
        step(self.process)
        self.took = ProcessInfo.processInfo.systemUptime - start
        next.resume()
      }.start()
    }
  }
}

@Test func aProcessCanBeEndedFromAnotherThread() async throws {
  for _ in 0..<20 {
    let child = Child("exec sleep 30")
    await child.on { try? $0.run() }
    #expect(child.process.isRunning)
    await child.on { $0.end() }
    #expect(!child.process.isRunning)
    #expect(child.took < 3)
  }
}

@Test func aProcessThatDoesNotListenIsKilled() async throws {
  let ready = FileManager.default.temporaryDirectory.appendingPathComponent("ending-\(UUID().uuidString)")
  defer { try? FileManager.default.removeItem(at: ready) }
  let child = Child("trap '' TERM; touch '\(ready.path)'; while :; do sleep 0.1; done")
  await child.on { try? $0.run() }
  let late = Date() + 5
  while !FileManager.default.fileExists(atPath: ready.path), Date() < late { try await Task.sleep(for: .milliseconds(10)) }
  await child.on { $0.end(within: 0.3) }
  #expect(!child.process.isRunning)
  #expect(child.process.terminationReason == .uncaughtSignal)
  #expect(child.process.terminationStatus == SIGKILL)
}

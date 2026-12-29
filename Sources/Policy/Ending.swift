import Foundation

extension Process {
  /// End it, and come back once it has ended. What doesn't listen within the limit is killed.
  ///
  /// `waitUntilExit` only hears of the end on the thread that started it. On any other it sometimes waits for good, and a
  /// queue changes its threads. Measured here: 6 of 400 times.
  public func end(within limit: TimeInterval = 5) {
    terminate()
    let late = Date() + limit
    while isRunning {
      if Date() > late { kill(processIdentifier, SIGKILL) }
      usleep(5_000)
    }
  }
}

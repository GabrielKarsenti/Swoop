import AppKit
import Policy

/// Runs real commands with the app's own permissions: `open -n Swoop.app --args --check-live`.
/// The list is fixed here. Accepting commands from arguments would let any program
/// borrow Swoop's access. Saves outcomes and Swoop's own messages, never window contents.
extension AppDelegate {
  private struct Step {
    let command: String
    let bundle: String?
    var title: String? = nil
    var reply: String? = nil
    /// The answer describes private content, so only pass or fail is saved.
    var hidden = false
  }
  private struct Entry: Encodable {
    let command: String
    let passed: Bool
    let message: String
    /// Bundle identifiers only: what was in front before and after the command.
    let before, after: String
    let seconds: Double
  }

  func checkLive() async -> Bool {
    let chrome = "com.google.Chrome"
    let steps = [
      Step(command: "ask what is 12 times 12", bundle: nil, reply: "144"),
      Step(command: "open calculator", bundle: "com.apple.calculator"),
      Step(command: "press 7", bundle: "com.apple.calculator"),
      Step(command: "what number is on my screen", bundle: "com.apple.calculator", reply: "7"),
      Step(command: "open chrome and open my gmail inbox", bundle: chrome, title: "inbox"),
      Step(command: "open starred", bundle: chrome, title: "starred"),
      Step(
        command: "what website is on my screen", bundle: chrome, hidden: true),
    ]
    var entries = [Entry]()
    for step in steps {
      // Open the pill first, as the shortcut does.
      show()
      let before = front
      let start = ProcessInfo.processInfo.systemUptime
      session.lastSeen = 0
      session.prompt = step.command
      session.submit()
      await session.job?.value
      var passed = !session.failed && !session.busy && session.proposal == nil
      if step.hidden {
        let answer = session.result.lowercased()
        passed =
          passed && session.lastSeen > 100 && !answer.isEmpty && !answer.contains("cannot see")
          && !answer.contains("can’t see") && !answer.contains("can't see")
      }
      if let reply = step.reply { passed = passed && session.result.lowercased().contains(reply) }
      if passed, let bundle = step.bundle { passed = await arrived(at: bundle, step.title) }
      entries.append(
        Entry(
          command: step.command, passed: passed,
          message: session.failed
            ? session.status : step.hidden
              ? "Answered from a picture with \(session.lastSeen) readable characters."
              : session.result,
          before: before, after: front,
          seconds: ((ProcessInfo.processInfo.systemUptime - start) * 10).rounded() / 10))
      session.stop("Ready on this Mac", preserveCache: true)
    }
    hide()
    let encoder = JSONEncoder()
    encoder.outputFormatting = .prettyPrinted
    try? encoder.encode(entries).write(
      to: Worker.root.appendingPathComponent("live-check.json"), options: .atomic)
    return entries.allSatisfy(\.passed)
  }

  private var front: String {
    NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none"
  }

  /// Wait for the app to be in front and, for a page, for its title to change.
  private func arrived(at bundle: String, _ title: String?) async -> Bool {
    for _ in 0..<40 {
      if let target = Target(NSWorkspace.shared.frontmostApplication), target.bundle == bundle {
        guard let title else { return true }
        if let window = try? target.window(), window.text("AXTitle").lowercased().contains(title) {
          return true
        }
      }
      try? await Task.sleep(for: .milliseconds(250))
    }
    return false
  }
}

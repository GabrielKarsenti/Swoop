import Foundation
import Policy

extension AppDelegate {
  /// Pairs with another computer's Swoop, or a stand-in for one, and asks it a few things the way the box does.
  func checkComputers(_ link: String) async -> Bool {
    func expect(_ holds: Bool, _ what: String) throws {
      guard holds else { throw Problem("Not so: " + what) }
      print("Computers · " + what)
    }
    func ask(_ text: String) async throws -> String {
      session.prompt = text
      session.submit()
      let end = ContinuousClock.now + .seconds(40)
      while session.busy, ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(50)) }
      return session.result.isEmpty ? session.status : session.result
    }
    do {
      try expect(!(await computers.pair("https://example.com")) && !computers.notice.isEmpty, "something else isn’t a pairing link")
      (session.autoApprove, session.mode) = (true, .auto)
      let eager = session.eagerness
      try expect(await computers.pair(link), "paired " + computers.notice)
      guard let other = computers.all.first else { return false }
      try expect(!(await computers.pair(link)) && computers.all.count == 1, "a link works once")
      // A test copy of Swoop has no right to open anything, but it knows what time it is.
      let isPC = other.name.contains("PC"), easy = isPC ? "open Notepad" : "what time is it"
      for text in ["On \(other.name), \(easy)", "What \(isPC ? "is two plus two" : "day is it"), on \(other.name)?"] {
        let said = try await ask(text)
        try expect(said.hasPrefix(other.name) && !session.failed, "“\(text)” → “\(said)”")
      }
      // Also when a first step was done here before the end of the sentence came.
      session.prompt = "Scroll down and \(easy) on \(other.name)"
      session.submit(done: [.action(.scroll(-1))], spoken: true)
      while session.busy { try await Task.sleep(for: .milliseconds(50)) }
      try expect(session.result.hasPrefix(other.name), "a request that began here still goes there: “\(session.result)”")
      if let question = other.state.question {
        other.answer(question, false)
        let end = ContinuousClock.now + .seconds(5)
        while other.state.question != nil, ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(50)) }
        try expect(other.state.question == nil, "a no from here counts there")
      }
      // “… on my PC” only comes at the end, so nothing may start here before that.
      try expect(eager != .none && session.eagerness == .none, "with another computer, steps wait for the end of the sentence")
      // The connection is new each time it is needed.
      other.rest()
      try expect(!other.isConnected, "it lets go")
      let again = try await other.ask(easy)
      try expect(again.hasPrefix(other.name), "and finds it again: “\(again)”")
      computers.forget(other)
      try await Task.sleep(for: .milliseconds(500))
      try expect(computers.all.isEmpty, "forgotten")
      do {
        _ = try await Wire.connect(other.pairing, .talk, as: Computers.device).0
        throw Trouble("It still lets this Mac in.")
      } catch let said as Trouble { throw said } catch { print("Computers · and it no longer lets this Mac in") }
      return true
    } catch {
      print("FAIL Computers · " + error.localizedDescription)
      return false
    }
  }
}

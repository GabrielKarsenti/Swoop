import AppKit
import Policy

/// How a step waits for the person's yes, for Careful and Standard. With full access none of this is used.
@MainActor
extension Session {
  /// Show the step and wait for the user's yes.
  func review(_ request: Proposal) {
    proposal = request
    end(
      request.yes.map { "Say “" + $0.words + "” to " + ($0 == .send ? "send this." : "go ahead.") }
        ?? "Review this step within 45 seconds.")
    // They may be reading the other app and not looking at the bar.
    if visit != nil { NSSound(named: "Glass")?.play() }
    expiry?.cancel()
    expiry = Task { [weak self] in
      // Only the time in which they could have said it counts, and not a pause.
      var left = 45
      while left > 0 {
        try? await Task.sleep(for: .seconds(1))
        guard let self, !Task.isCancelled, self.proposal?.id == request.id else { return }
        if !self.isHeld { left -= 1 }
      }
      guard let self, !Task.isCancelled, self.proposal?.id == request.id else { return }
      self.closeReply("I waited for your yes, but it didn’t come.", failed: true)
      self.proposal = nil
      self.sequence = []
      self.endPursuit()
      self.failed = true
      self.status = self.letGo("Review expired. Ask again.")
      Desktop.clear()
      self.leave("The user didn’t say yes to “" + request.title + "” in time, so it did not run.")
    }
  }
  /// “… and send it” is already a yes, once for each time they said it, and so are “delete the
  /// note” and “buy it”. Only their own words count, and only for a button that does what they said.
  func preapproved(_ request: Proposal) -> Bool {
    guard request.yes != nil, !request.guess else { return false }
    let words = ownWords
    let consent = Consent.read(words)
    let sends = sentOnRequest < consent.verbs.count
    guard let deed = request.deed else {
      // Return, or a Send button without a name.
      return request.action == .send && consent.covers(nil) && sends
    }
    if [.send, .post, .submit].contains(deed) { return consent.covers(request.label) && sends }
    // “Press enter” in a terminal runs the command.
    if deed == .run, request.action == .send, consent.covers(nil), sends { return true }
    guard Asked.read(words).covers(deed, request.label ?? request.title, done: didOnRequest, dialog: request.dialog, message: request.message) else {
      return false
    }
    // Nobody can say yes to a price they can't see. A table for two has none, a hotel room does.
    if deed == .book, request.price == nil { return !(request.state?.lines ?? []).contains { !Deed.amounts(in: $0).isEmpty } }
    return deed != .pay || request.price != nil
  }
}

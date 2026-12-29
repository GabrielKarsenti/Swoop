import Foundation
import Policy

/// What happens to a step while full access is on: it runs. The older way, with questions, reviews and
/// countdowns, is in the folder AskFirst.
@MainActor
extension Session {
  /// Do it now. Nothing here waits for a yes. When a step can't work, whoever planned it hears why and
  /// finds another way.
  func doFreely(_ request: Proposal, _ next: Intent, id: UUID) async throws {
    let weighs = request.yes != nil
    if let yes = request.yes, let wish = theirWish(request.title, sends: yes == .send) {
      if let pursuit {
        pursuit.failed(request.title, wish.why, isMistake: false)
      } else if !wish.isFinal, canThink {
        // Whether it happened already, or when it should, takes a look and some thought.
        sequence = [.pursue(goal)]
      } else {
        sequence = []
        notice = "I didn’t do this yet, as you wanted: " + request.title + "."
      }
      return
    }
    guard request.decision.disposition(autoApprove: true) != .blocked else { return try goAround(request, next) }
    guard weighs else {
      do { try await attempt(request, approved: true, id: id) } catch is Detour { again(next) }
      return
    }
    let before = (sentOnRequest, didOnRequest)
    tally(request)
    Desktop.acted = true
    defer { if !Desktop.acted { (sentOnRequest, didOnRequest) = before } }
    do {
      // The box is read again, so what is shown is what goes.
      try await deliver(request.action == .send && !request.boxless ? try await letter(id, expecting: nil) : request, brief: true, id: id)
    } catch let error as Problem where pursuit != nil {
      try check(id)
      pursuit?.failed(request.title, error.message)
    }
  }
  /// Their own words can still hold a step: “don't send it yet”. That is what they asked for, and no question.
  func theirWish(_ title: String, sends: Bool) -> (why: String, isFinal: Bool)? {
    let words = ownWords
    if Consent.keepsBack(words, sends: sends) { return ("The user wants to see it first. Leave it ready, don’t do this step, and go on with the rest of the request.", true) }
    // Said once, and the second time the step runs.
    if isRepeat, pursuit?.told.insert(title).inserted != false { return ("Swoop was closed in the middle of this, so it may have happened already. Look for it on the screen first. Do this step again only if it didn’t.", false) }
    // The brain knows about times and conditions from its rules. The built-in ones can't judge them, so the brain takes over.
    if pursuit == nil, Consent.isTied(words) { return ("The user’s words put this off or tie it to a condition.", false) }
    return nil
  }
}

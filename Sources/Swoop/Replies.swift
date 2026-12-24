import Foundation
import Policy

/// What Swoop answered or did goes next to the request in the history.
@MainActor
extension Session {
  /// The request stopped moving. When it waits for a yes, this is replaced once that is settled.
  func noteReply() {
    guard replying else { return }
    if let proposal {
      records.reply("I asked you first: " + proposal.title + ".", steps: completed, failed: false)
      return
    }
    replying = false
    var text = failed ? status : result
    // The steps are listed underneath, so their number isn't needed.
    let count = "\(completed.count) steps · "
    if text.hasPrefix(count) { text.removeFirst(count.count) }
    records.reply(text, steps: completed, failed: failed)
  }
  /// The request ended some other way than by being done.
  func closeReply(_ text: String, failed: Bool = false) {
    guard replying else { return }
    replying = false
    records.reply(text, steps: completed, failed: failed)
  }
}

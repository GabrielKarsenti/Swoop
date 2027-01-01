import Foundation

/// A question that stands on the Mac's screen, such as macOS's “Allow” or Claude's, for a phone that shows that screen. The
/// person answers it there with their own finger, in place of moving the picture closer and pressing it.
public struct ScreenAsk: Codable, Equatable, Sendable, Identifiable {
  public var id: UUID
  /// Who asks: “Claude”, “ChatGPT” or “macOS”.
  public var asker: String
  public var title: String
  /// What it is about, such as the whole command.
  public var details: String
  /// What to look at closely before a yes. Empty most of the time.
  public var note: String
  /// What the button that says yes does. Not “Approve” where it counts for more than this once.
  public var yes: String
  public init(id: UUID = UUID(), asker: String, title: String, details: String = "", note: String = "", yes: String = "Approve") {
    (self.id, self.asker, self.title, self.details, self.note, self.yes) = (id, asker, title, details, note, yes)
  }
}

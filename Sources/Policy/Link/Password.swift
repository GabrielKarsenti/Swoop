import Foundation

/// A password box in front on the Mac, for the device that asked about it.
public struct PasswordBox: Codable, Equatable, Sendable, Identifiable {
  public var id: UUID
  /// The website or the app it belongs to, read from the Mac’s screen and not from the page’s words.
  public var place: String
  /// The page is encrypted, or it isn’t a page.
  public var isSafe: Bool
  /// It is the Mac’s own lock screen.
  public var unlocks: Bool?
  public init(id: UUID, place: String, isSafe: Bool, unlocks: Bool? = nil) {
    (self.id, self.place, self.isSafe, self.unlocks) = (id, place, isSafe, unlocks)
  }
}

/// What the person said while the password card was open. The card on the phone is the only place
/// that has the whole password, so the Mac sends each piece there and keeps none.
public enum PasswordEdit: Codable, Equatable, Sendable {
  case add(String)
  /// The last character.
  case erase
  /// What was said last.
  case undo
  case clear
  /// It is complete, so the phone sends it.
  case type
  case cancel
}

/// The password on the phone, while the card is open.
public struct PasswordDraft: Equatable, Sendable {
  public static let limit = 200
  public var text = ""
  private var pieces = [String]()
  public init() {}
  /// True when it is ready to be typed.
  public mutating func apply(_ edit: PasswordEdit) -> Bool {
    switch edit {
    case .add(let piece):
      guard text.count + piece.count <= Self.limit else { return false }
      text += piece
      pieces.append(piece)
    case .erase:
      if !text.isEmpty { text.removeLast() }
      pieces = []
    case .undo:
      guard let last = pieces.popLast(), text.hasSuffix(last) else { return false }
      text.removeLast(last.count)
    case .clear, .cancel: self = PasswordDraft()
    case .type: return !text.isEmpty
    }
    return false
  }
}

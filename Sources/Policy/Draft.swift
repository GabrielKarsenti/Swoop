import Foundation

/// What was said for a text box and isn't in it yet, one piece for each pause. Swoop types a
/// thought once it is complete, so nobody watches half sentences being corrected.
public struct Draft: Equatable, Sendable {
  public private(set) var pieces = [String]()
  private var current = ""
  public init() {}
  public var isEmpty: Bool { pieces.isEmpty && current.trimmingCharacters(in: .whitespaces).isEmpty }
  public mutating func add(_ text: String) { current += text }
  /// Take back this many characters of what is being said, and put the right words there.
  public mutating func fix(_ count: Int, _ text: String) {
    current.removeLast(min(count, current.count))
    current += text
  }
  public mutating func pause() {
    let piece = current.trimmingCharacters(in: .whitespaces)
    if !piece.isEmpty { pieces.append(piece) }
    current = ""
  }
  /// Drop the last piece. False when there is none, so it has to go from the box instead.
  public mutating func scratch() -> Bool {
    pause()
    return pieces.popLast() != nil
  }
  /// Everything so far, which leaves nothing behind.
  public mutating func take() -> [String] {
    pause()
    defer { pieces = [] }
    return pieces
  }
}

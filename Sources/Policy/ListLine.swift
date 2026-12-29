import Foundation

/// Shift Return in the chat bar. In a list the next line gets its own dash or number.
public enum ListLine {
  public struct Edit: Equatable, Sendable {
    public var range: NSRange
    public var text: String
    public init(range: NSRange, text: String) { (self.range, self.text) = (range, text) }
  }
  /// The dash or number a line starts with, and the one after it.
  private static func mark(_ line: String) -> (this: String, next: String)? {
    let indent = String(line.prefix { $0 == " " || $0 == "\t" })
    let rest = line.dropFirst(indent.count)
    for dash in ["- [ ] ", "- [x] ", "- ", "* ", "• "] where rest.hasPrefix(dash) {
      return (indent + dash, indent + (dash == "- [x] " ? "- [ ] " : dash))
    }
    let digits = rest.prefix { $0.isASCII && $0.isNumber }
    guard (1...3).contains(digits.count), let n = Int(digits), let end = rest.dropFirst(digits.count).first, ".)".contains(end),
      rest.dropFirst(digits.count + 1).first == " "
    else { return nil }
    return (indent + digits + String(end) + " ", indent + "\(n + 1)" + String(end) + " ")
  }
  public static func broken(_ text: String, at selection: NSRange) -> Edit {
    let all = text as NSString
    guard selection.location <= all.length else { return Edit(range: selection, text: "\n") }
    let start = all.lineRange(for: NSRange(location: selection.location, length: 0)).location
    let before = all.substring(with: NSRange(location: start, length: selection.location - start))
    guard let mark = mark(before) else { return Edit(range: selection, text: "\n") }
    // A line with only its mark: the list is over, so the mark goes and the cursor stays.
    if before == mark.this, selection.length == 0 {
      return Edit(range: NSRange(location: start, length: selection.location - start), text: "")
    }
    return Edit(range: selection, text: "\n" + mark.next)
  }
}

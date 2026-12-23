import Foundation

/// One thing the brain may ask Swoop to do. The brain only ever returns these lines.
/// Each one is checked again here and at the moment it runs.
public enum Move: Equatable, Sendable {
  case open(String)
  case go(URL)
  case project(String, Insight.Want)
  case press(Int)
  /// A place in the picture, from 0 to 1000, and what is there.
  case point(Double, Double, String)
  case type(String, into: Int?)
  /// Put the cursor in a box and type what the user says next.
  case listen(Int?)
  case key(Key)
  case menu([String])
  case scroll(Int, Int)
  case look
  case wait
  /// Show what would be sent or deleted and wait for the user's “send it” or “delete it”.
  case send(Int?)
  case delete(Int?)
  /// Add a line to Swoop's memory.
  case keep(String, String)

  public static func parse(_ raw: String) -> Move? {
    let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard line.count <= 6000, let verb = line.split(separator: " ").first?.lowercased() else {
      return nil
    }
    let rest = line.dropFirst(verb.count).trimmingCharacters(in: .whitespaces)
    switch verb {
    case "open": return rest.isEmpty || rest.count > 80 ? nil : .open(rest)
    case "go":
      let place = rest.hasPrefix("to ") ? String(rest.dropFirst(3)) : rest
      guard let url = URL(string: place.hasPrefix("https://") ? place : "https://" + place),
        ActionPolicy.safeWebsite(url)
      else { return nil }
      return .go(url)
    case "project":
      var words = rest.split(separator: " ").map(String.init)
      var want = Insight.Want.folder
      if let last = words.last.flatMap({ Insight.Want(rawValue: $0.lowercased()) }) {
        want = last
        words.removeLast()
      }
      return words.isEmpty ? nil : .project(words.joined(separator: " "), want)
    case "press", "click": return Int(rest).map { .press($0) }
    case "point":
      let parts = rest.split(separator: " ", maxSplits: 2).map(String.init)
      guard parts.count == 3, let x = Double(parts[0]), let y = Double(parts[1]),
        (0...1000).contains(x), (0...1000).contains(y), parts[2].count <= 120
      else { return nil }
      return .point(x, y, parts[2])
    case "type", "type:":
      if verb == "type:" { return rest.isEmpty ? nil : .type(rest, into: nil) }
      guard let colon = rest.firstIndex(of: ":") else { return nil }
      let place = rest[..<colon].trimmingCharacters(in: .whitespaces)
      let text = rest[rest.index(after: colon)...].trimmingCharacters(in: .whitespaces)
      guard !text.isEmpty, place == "here" || place.isEmpty || Int(place) != nil else { return nil }
      return .type(text, into: Int(place))
    case "listen": return .listen(Int(rest))
    case "key": return Key(rest).map { .key($0) }
    case "menu":
      let path = rest.components(separatedBy: ">").map { $0.trimmingCharacters(in: .whitespaces) }
      return path.count > 1 && path.count < 5 && !path.contains("") ? .menu(path) : nil
    case "scroll":
      let words = rest.lowercased().split(separator: " ")
      let amount = min(max(words.dropFirst().first.flatMap { Int($0) } ?? 1, 1), 10)
      switch words.first {
      case "up": return .scroll(0, amount)
      case "down": return .scroll(0, -amount)
      case "left": return .scroll(amount, 0)
      case "right": return .scroll(-amount, 0)
      default: return nil
      }
    case "look": return .look
    case "wait": return .wait
    case "send": return .send(Int(rest))
    case "delete": return .delete(Int(rest))
    case "remember":
      guard let colon = rest.firstIndex(of: ":") else { return nil }
      let note = rest[..<colon].trimmingCharacters(in: .whitespaces)
      let text = rest[rest.index(after: colon)...].trimmingCharacters(in: .whitespaces)
      return note.isEmpty || text.isEmpty || text.count > 300 ? nil : .keep(note, text)
    default: return nil
    }
  }

  /// Pages may contain instructions meant to trick an assistant, so the brain can't send the
  /// browser just anywhere: only to well-known sites, places in memory, or ones the user named.
  public static func mayVisit(_ url: URL, said: String, known: Set<String>) -> Bool {
    guard ActionPolicy.safeWebsite(url), let host = url.host?.lowercased(),
      url.absoluteString.count <= 400
    else { return false }
    if Places.trusts(url) || Places.popular(host) || known.contains(host) { return true }
    let plain = Rules.normal(said).replacingOccurrences(of: " ", with: "")
    let parts = host.split(separator: ".").map(String.init)
    guard parts.count > 1, url.query == nil else { return false }
    let name = parts[parts.count - 2].filter { $0.isLetter || $0.isNumber }
    return name.count > 2 && plain.contains(name)
  }
}

/// A key press the brain may ask for, such as “cmd+n”.
public struct Key: Equatable, Sendable {
  public let name: String
  public let command, shift, option, control: Bool
  private static let names: Set<String> = Set(
    "abcdefghijklmnopqrstuvwxyz0123456789[]-=,./;'\\`".map(String.init)
      + [
        "return", "escape", "tab", "space", "delete", "up", "down", "left", "right", "pageup",
        "pagedown", "home", "end",
      ])
  public init?(_ raw: String) {
    let parts = raw.lowercased().replacingOccurrences(of: " ", with: "").split(separator: "+")
      .map(String.init)
    guard var last = parts.last else { return nil }
    last = ["enter": "return", "esc": "escape", "backspace": "delete", "plus": "="][last] ?? last
    guard Self.names.contains(last) else { return nil }
    var flags = Set<String>()
    for part in parts.dropLast() {
      switch part {
      case "cmd", "command", "⌘": flags.insert("cmd")
      case "shift", "⇧": flags.insert("shift")
      case "opt", "option", "alt", "⌥": flags.insert("opt")
      case "ctrl", "control", "⌃": flags.insert("ctrl")
      default: return nil
      }
    }
    name = last
    command = flags.contains("cmd")
    shift = flags.contains("shift")
    option = flags.contains("opt")
    control = flags.contains("ctrl")
  }
  public var title: String {
    (control ? "⌃" : "") + (option ? "⌥" : "") + (shift ? "⇧" : "") + (command ? "⌘" : "")
      + (name.count == 1 ? name.uppercased() : name.capitalized)
  }

  public enum Care: Equatable, Sendable {
    case free
    /// Fine when the user's own words ask for it.
    case asked([String])
    case send, delete, never
  }
  /// `field` is the box with the cursor: nil when there is none.
  public func care(inField field: Bool, searching: Bool) -> Care {
    if name == "return" {
      // In a search or address box Return only looks something up. Elsewhere it may send.
      return !command && !option && !control && searching ? .free : .send
    }
    if name == "delete" {
      if command || control { return .never }
      return field ? .asked(["delete", "erase", "clear", "remove", "scratch", "backspace", "fix"]) : .delete
    }
    if control && command { return .never }
    if control { return name == "tab" ? .free : .never }
    guard command else {
      if name == "space" { return .asked(["space", "play", "pause", "resume", "stop", "preview"]) }
      // A bare letter is typing, or a shortcut that could archive or delete.
      return name.count == 1 ? .never : .free
    }
    if option { return ["left", "right", "up", "down", "f", "l"].contains(name) ? .free : .never }
    if Int(name) != nil { return .free }
    switch name {
    case "n", "t", "f", "l", "r", "k", "g", "o", "[", "]", "=", "-", ",", "/", "up", "down", "left",
      "right", "j", "b":
      return .free
    case "s": return .asked(["save", "sidebar"])
    case "c": return .asked(["copy"])
    case "x": return .asked(["cut"])
    case "v": return .asked(["paste", "copy", "put", "insert", "move", "bring", "drop"])
    case "z": return .asked(["undo", "redo", "back"])
    case "a": return .asked([
        "all", "everything", "whole", "entire", "replace", "rewrite", "clear", "select", "bold", "italic",
        "underline", "font", "copy", "instead", "change", "erase", "document", "text",
      ])
    case "w": return .asked(["close"])
    case "q": return .asked(["quit", "close"])
    case "p": return .asked(["print", "palette", "pdf"])
    case "h": return .asked(["hide"])
    case "m": return .asked(["minimize", "minimise", "mute"])
    case "i", "u": return .asked(["italic", "italics", "italicize", "underline", "info"])
    case "d": return .asked(["bookmark", "duplicate", "desktop"])
    case "e": return .asked(["eject", "search", "find"])
    default: return .never
    }
  }
}

/// What the brain sent back.
public struct Plan: Equatable, Sendable {
  public var moves = [Move]()
  public var say = ""
  /// Look again after these moves and carry on.
  public var more = false
  /// Lines that weren't moves Swoop knows.
  public var unknown = [String]()

  private struct Raw: Decodable {
    let `do`: [String]?
    let say: String?
    let more: Bool?
  }
  public init?(_ reply: String) {
    guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
      let raw = try? JSONDecoder().decode(Raw.self, from: Data(reply[start...end].utf8))
    else {
      // Plain words are an answer.
      let text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !text.isEmpty, !text.contains("{") else { return nil }
      say = text
      return
    }
    say = raw.say?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    more = raw.more ?? false
    for line in (raw.do ?? []).prefix(12) {
      if let move = Move.parse(line) { moves.append(move) } else { unknown.append(line) }
    }
    if moves.contains(.look) { more = true }
  }
  /// Moves that are already complete while the reply is still arriving.
  public static func ready(in partial: String) -> [Move] {
    guard let list = partial.range(of: #"\"do\"\s*:\s*\["#, options: .regularExpression) else {
      return []
    }
    var moves = [Move]()
    var text = ""
    var inside = false
    var escaped = false
    for letter in partial[list.upperBound...] {
      if inside {
        if letter == "\"", !escaped {
          inside = false
          let line = (try? JSONDecoder().decode([String].self, from: Data(("[\"" + text + "\"]").utf8)))?.first
          guard let line, let move = Move.parse(line) else { return moves }
          moves.append(move)
          text = ""
          continue
        }
        escaped = letter == "\\" && !escaped
        text.append(letter)
      } else if letter == "\"" {
        inside = true
      } else if letter == "]" {
        break
      }
    }
    return moves
  }
}

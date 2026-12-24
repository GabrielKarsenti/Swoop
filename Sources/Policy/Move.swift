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
  /// Replace everything in a box, such as a draft the user wants changed.
  case rewrite(String, into: Int?)
  /// Save how the user likes things done.
  case learn(String)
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
  /// Send a message in the live chat the user asked for, then wait for the answer.
  case chat(String, into: Int?)
  /// Wait until the other side of the chat writes.
  case await
  /// Ask the user something and wait for their answer.
  case ask(String)
  /// Give up on the chat because the user wants something else.
  case leave
  /// Pictures of every display and a list of the open windows.
  case survey
  /// Draw on the screen, over everything, without touching it.
  case draw(Drawing)
  /// Mark one spot, say what to do there and wait until the user has done it.
  case teach(Area, String)
  /// Keep an eye on the front window and speak up when this is true. Then maybe carry on.
  case watch(String, then: String?)
  case later(Later)
  /// Flip one of Swoop's own switches, or change how much it does without asking.
  case set(OwnSetting, Bool)
  case reach(OwnReach)

  /// A numbered item, or a part of the picture: left, top, width and height from 0 to 1000.
  public enum Area: Equatable, Sendable {
    case item(Int)
    case spot(Double, Double, Double, Double)
  }
  public enum Drawing: Equatable, Sendable {
    case ring(Area, String)
    case arrow(from: [Double], to: [Double], String)
    case note(Double, Double, String)
  }
  /// “4” or “120 300 80 40” before the colon, and the words after it.
  private static func marked(_ rest: String) -> (numbers: [Double], text: String)? {
    guard let colon = rest.firstIndex(of: ":") else { return nil }
    let parts = rest[..<colon].split(separator: " ")
    let numbers = parts.compactMap { Double($0) }
    let text = rest[rest.index(after: colon)...].trimmingCharacters(in: .whitespaces)
    guard numbers.count == parts.count, !numbers.isEmpty, text.count <= 160 else { return nil }
    return (numbers, text)
  }
  private static func area(_ numbers: [Double]) -> Area? {
    if numbers.count == 1 { return Int(exactly: numbers[0]).map { .item($0) } }
    guard numbers.count == 4, numbers.allSatisfy((0...1000).contains), numbers[2] > 0, numbers[3] > 0 else { return nil }
    return .spot(numbers[0], numbers[1], numbers[2], numbers[3])
  }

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
    case "chat:": return rest.isEmpty ? nil : .chat(rest, into: nil)
    case "await": return .await
    case "leave": return .leave
    case "ask", "ask:": return rest.isEmpty ? nil : .ask(rest)
    case "learn", "learn:": return rest.isEmpty || rest.count > 200 ? nil : .learn(rest)
    case "type", "type:", "chat", "rewrite", "rewrite:":
      if verb == "type:" { return rest.isEmpty ? nil : .type(rest, into: nil) }
      if verb == "rewrite:" { return rest.isEmpty ? nil : .rewrite(rest, into: nil) }
      guard let colon = rest.firstIndex(of: ":") else { return nil }
      let place = rest[..<colon].trimmingCharacters(in: .whitespaces)
      let text = rest[rest.index(after: colon)...].trimmingCharacters(in: .whitespaces)
      guard !text.isEmpty, place == "here" || place.isEmpty || Int(place) != nil else { return nil }
      if verb == "rewrite" { return .rewrite(text, into: Int(place)) }
      return verb == "chat" ? .chat(text, into: Int(place)) : .type(text, into: Int(place))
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
    case "look": return ["all", "desktop", "everywhere"].contains(rest.lowercased()) ? .survey : .look
    case "circle":
      guard let (numbers, text) = marked(rest), let area = area(numbers) else { return nil }
      return .draw(.ring(area, text))
    case "arrow":
      guard let (numbers, text) = marked(rest), numbers.count == 4, numbers.allSatisfy((0...1000).contains) else { return nil }
      return .draw(.arrow(from: Array(numbers[0...1]), to: Array(numbers[2...3]), text))
    case "note":
      guard let (numbers, text) = marked(rest), numbers.count == 2, numbers.allSatisfy((0...1000).contains), !text.isEmpty else { return nil }
      return .draw(.note(numbers[0], numbers[1], text))
    case "teach":
      guard let (numbers, text) = marked(rest), let area = area(numbers), !text.isEmpty else { return nil }
      return .teach(area, text)
    case "watch", "watch:":
      let parts = rest.components(separatedBy: " THEN: ")
      let wish = parts[0].trimmingCharacters(in: .whitespaces)
      let next = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
      return wish.isEmpty || wish.count > 300 || parts.count > 2 || next.count > 400 ? nil : .watch(wish, then: next.isEmpty ? nil : next)
    case "later":
      guard let gap = rest.range(of: ": "), let when = Later.moment(String(rest[..<gap.lowerBound])) else { return nil }
      let text = rest[gap.upperBound...].trimmingCharacters(in: .whitespaces)
      let says = text.lowercased().hasPrefix("say ")
      let words = says ? text.dropFirst(4).trimmingCharacters(in: .whitespaces) : text
      return words.isEmpty || words.count > 400 ? nil : .later(Later(when, words, says: says))
    case "set":
      let words = rest.lowercased().split(separator: " ").map(String.init)
      guard words.count == 2 else { return nil }
      if words[0] == "access" { return OwnReach(rawValue: words[1]).map { .reach($0) } }
      guard let setting = OwnSetting(name: words[0]), ["on", "off"].contains(words[1]) else { return nil }
      return .set(setting, words[1] == "on")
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
  /// “Command Shift N” or “⌘⇧N”. Needs at least one held key, so “press N” stays a button.
  public init?(spoken raw: String) {
    var text = raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .!"))
    for (symbol, name) in [("⌘", "cmd "), ("⇧", "shift "), ("⌥", "opt "), ("⌃", "ctrl ")] {
      text = text.replacingOccurrences(of: symbol, with: name)
    }
    let parts = text.replacingOccurrences(of: "+", with: " ").split(separator: " ").map(String.init)
      .filter { $0 != "and" && $0 != "key" }
    guard (2...5).contains(parts.count), let key = Key(parts.joined(separator: "+")),
      key.command || key.option || key.control
    else { return nil }
    self = key
  }
  public var title: String {
    (control ? "⌃" : "") + (option ? "⌥" : "") + (shift ? "⇧" : "") + (command ? "⌘" : "")
      + (name.count == 1 ? name.uppercased() : name.capitalized)
  }

  public enum Care: Equatable, Sendable {
    case free
    /// Fine when the user's own words ask for it.
    case asked([String])
    case send, delete
    /// Locks, logs out or force quits, so the user has to have asked for that.
    case act(Deed)
  }
  private static let erasing = ["delete", "erase", "clear", "remove", "scratch", "backspace", "fix", "replace", "rewrite"]
  private static let byName = ["press", "hit", "key", "shortcut", "control", "ctrl", "command", "option"]
  /// `field` is the box with the cursor: nil when there is none.
  public func care(inField field: Bool, searching: Bool) -> Care {
    if name == "return" {
      // In a search or address box Return only looks something up. Elsewhere it may send.
      return !command && !option && !control && searching ? .free : .send
    }
    if name == "delete" { return field ? .asked(Self.erasing) : .delete }
    if name == "escape", command, option { return .act(.power) }
    if name == "q", command {
      return control ? .act(.power) : shift ? .act(.sign) : .asked(["quit", "close"])
    }
    if control {
      if command { return name == "f" || name == "space" ? .free : .asked(Self.byName) }
      if ["tab", "up", "down", "left", "right"].contains(name) { return .free }
      return .asked(Self.byName + ["stop", "cancel", "interrupt", "end"])
    }
    guard command else {
      if name == "space" { return .asked(["space", "play", "pause", "resume", "stop", "start", "preview"]) }
      // A bare letter is typing, or a shortcut that could archive or delete.
      return name.count == 1 ? .asked(Self.byName) : .free
    }
    switch name {
    case "c": return .asked(["copy"])
    case "x": return .asked(["cut", "move"])
    // What was copied last could be a password.
    case "v": return .asked(["paste", "copy", "put", "insert", "move", "bring", "drop"])
    case "w": return .asked(["close"])
    default: return .free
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
    let looks = moves.contains {
      if case .teach = $0 { return true }
      return $0 == .look || $0 == .survey
    }
    if looks { more = true }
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

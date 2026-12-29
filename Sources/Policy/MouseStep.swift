import Foundation

/// What a hand on the mouse does besides a plain click: the other buttons, holding, dragging, hovering and the wheel.
/// The brain writes it in one line, such as “drag 4 Budget to 9 Archive”.
public struct MouseStep: Equatable, Sendable {
  public enum Kind: Equatable, Sendable {
    case click, double, triple, right, middle, hold, hover, drag
    /// Turns the wheel, in screens. Left and up are positive, like in `Move.scroll`.
    case wheel(Int, Int)
    /// Whether it can set something off. A right click only opens a menu, and its entries are judged when one is chosen.
    public var acts: Bool {
      switch self {
      case .right, .hover, .wheel: return false
      default: return true
      }
    }
  }
  public enum Place: Equatable, Sendable {
    /// An item by its number, with the first words of its name to be sure.
    case item(Int, String?)
    /// A place in the picture of the window, from 0 to 1000, and what is there.
    case spot(Double, Double, String)
    /// The same in the picture of a whole display, which can be in another window.
    case display(Int, Double, Double, String)
    /// How far along the slider that is dragged, in percent.
    case share(Double)
  }
  public enum Tense: Sendable { case now, going, done }

  public var kind: Kind
  public var places: [Place]
  /// Held down all the while.
  public var keys: [HeldKey]
  /// How long the button stays down before anything else happens.
  public var seconds: Double?
  /// More would leave someone's mouse taken for too long.
  public static let longest = 10.0
  public static let mostStops = 10

  public init(_ kind: Kind, _ places: [Place], keys: [HeldKey] = [], seconds: Double? = nil) {
    (self.kind, self.places, self.keys, self.seconds) = (kind, places, keys, seconds)
  }

  /// It goes to a place outside the window in front.
  public var leaves: Bool {
    places.contains { if case .display = $0 { true } else { false } }
  }

  // MARK: Reading

  private static let key = #"(?:cmd|command|⌘|shift|⇧|opt|option|alt|⌥|ctrl|control|⌃)"#
  private static let verbs: [(String, Kind)] = [
    (#"(?:(?:press|click|tap)[ -]and[ -]hold|long[ -]?(?:press|click)|hold)"#, .hold),
    (#"right[ -]?click"#, .right), (#"double[ -]?click"#, .double), (#"triple[ -]?click"#, .triple), (#"middle[ -]?click"#, .middle),
    (#"hover(?: over| on)?"#, .hover), (#"drag(?:[ -]and[ -]drop)?"#, .drag), (#"(?:click|press|point)"#, .click),
    (#"scroll"#, .wheel(0, 0)),
  ]
  /// Nil for anything else, a plain click or scroll included.
  public static func parse(_ line: String) -> MouseStep? {
    for (verb, kind) in verbs {
      guard let head = line.range(of: "^(?i:(?:" + key + #" ?\+ ?)*"# + verb + #")(?=[ :]|$)"#, options: .regularExpression) else { continue }
      let keys = line[head].components(separatedBy: "+").dropLast().compactMap { HeldKey(spoken: $0) }
      var rest = line[head.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: " :"))
      if case .wheel = kind { return wheel(rest, keys) }
      var seconds: Double?
      if kind == .hold || kind == .drag, let time = rest.range(of: #"^(?i:for )?\d+(?:\.\d+)? ?(?i:s|secs?|seconds?)(?= |$)"#, options: .regularExpression) {
        seconds = Double(rest[time].filter { $0.isNumber || $0 == "." }).map { min(max($0, 0.1), longest) }
        rest = rest[time.upperBound...].trimmingCharacters(in: .whitespaces)
      }
      if kind == .drag {
        let stops = split(rest).map { place($0) }
        guard (2...mostStops).contains(stops.count), !stops.contains(nil) else { return nil }
        let places = stops.compactMap { $0 }
        if case .share = places[0] { return nil }
        return MouseStep(kind, places, keys: Array(Set(keys)).sorted { $0.rawValue < $1.rawValue }, seconds: seconds)
      }
      guard let place = place(rest) else { return nil }
      switch place {
      case .share: return nil
      // What it is has to be said, or nothing could weigh it.
      case .spot(_, _, let name), .display(_, _, _, let name): if kind.acts, name.isEmpty { return nil }
      case .item: break
      }
      // A plain click has its own two steps, apart from one outside the window.
      if kind == .click, keys.isEmpty { guard case .display = place else { return nil } }
      return MouseStep(kind, [place], keys: Array(Set(keys)).sorted { $0.rawValue < $1.rawValue }, seconds: seconds)
    }
    return nil
  }
  /// It names a spot past the end of the scale, as when it counts in pixels.
  public static func isOffScale(_ line: String) -> Bool {
    parse(line) == nil
      && line.range(of: #"(?i)\b(?:point|spot|display [1-9]) (?:[1-9]\d{3}\d*[, ]+\d+|\d+[, ]+[1-9]\d{3}\d*)\b"#, options: .regularExpression) != nil
  }
  /// “down 2 at 14 Sidebar”.
  private static func wheel(_ rest: String, _ keys: [HeldKey]) -> MouseStep? {
    guard let way = rest.range(of: #"^(?i:up|down|left|right)(?: \d+)?(?= |$)"#, options: .regularExpression) else { return nil }
    let words = rest[way].lowercased().split(separator: " ")
    let amount = min(max(words.dropFirst().first.flatMap { Int($0) } ?? 1, 1), 10)
    var after = rest[way.upperBound...].trimmingCharacters(in: .whitespaces)
    var places = [Place]()
    if let word = after.range(of: #"^(?i:screens? )?(?i:at|on|in|over) "#, options: .regularExpression) {
      after = after[word.upperBound...].trimmingCharacters(in: .whitespaces)
      guard let place = place(after) else { return nil }
      if case .share = place { return nil }
      places = [place]
    }
    guard !places.isEmpty || !keys.isEmpty else { return nil }
    let kind: Kind
    switch words[0] {
    case "up": kind = .wheel(0, amount)
    case "down": kind = .wheel(0, -amount)
    case "left": kind = .wheel(amount, 0)
    default: kind = .wheel(-amount, 0)
    }
    return MouseStep(kind, places, keys: keys)
  }
  /// The stops of a drag. A name can have “to” in it, so only one that is followed by a place counts.
  private static func split(_ text: String) -> [String] {
    var parts = [String]()
    var left = Substring(text)
    while let gap = left.range(of: #" +(?i:to|onto|into|->|→) +(?=(?i:item |point |spot |display )?\d)"#, options: .regularExpression) {
      parts.append(String(left[..<gap.lowerBound]))
      left = left[gap.upperBound...]
    }
    return parts + [String(left)]
  }
  static func place(_ raw: String) -> Place? {
    var text = raw.trimmingCharacters(in: .whitespaces)
    guard text.count <= 200 else { return nil }
    if let word = text.range(of: #"^(?i:from|on|at|over|item) (?=\S)"#, options: .regularExpression) { text.removeSubrange(word) }
    if let share = text.range(of: #"^\d{1,3}(?:\.\d+)? ?%"#, options: .regularExpression) {
      return Double(text[share].filter { $0.isNumber || $0 == "." }).flatMap { (0...100).contains($0) ? .share($0) : nil }
    }
    /// Two numbers and the name after them.
    func spot(_ words: Substring) -> (Double, Double, String)? {
      let parts = words.split(separator: " ", maxSplits: 2).map(String.init)
      guard parts.count > 1, let x = Double(parts[0].trimmingCharacters(in: [","])), let y = Double(parts[1].trimmingCharacters(in: [",", ":"])),
        (0...1000).contains(x), (0...1000).contains(y)
      else { return nil }
      return (x, y, clean(parts.count > 2 ? parts[2] : ""))
    }
    if let head = text.range(of: #"^(?i:display) (?=\d)"#, options: .regularExpression) {
      let words = text[head.upperBound...]
      if let number = words.first?.wholeNumberValue, (1...9).contains(number), words.dropFirst().first == " ",
        let (x, y, name) = spot(words.dropFirst(2))
      {
        return .display(number, x, y, name)
      }
      return spot(words).map { .display(1, $0, $1, $2) }
    }
    if let head = text.range(of: #"^(?i:point|spot) (?=\d)"#, options: .regularExpression) {
      return spot(text[head.upperBound...]).map { .spot($0, $1, $2) }
    }
    if let (x, y, name) = spot(text[...]) { return .spot(x, y, name) }
    let parts = text.split(separator: " ", maxSplits: 1).map(String.init)
    guard let first = parts.first, let number = Int(first.trimmingCharacters(in: CharacterSet(charactersIn: ":,."))) else { return nil }
    let name = clean(parts.count > 1 ? parts[1] : "")
    return .item(number, name.isEmpty ? nil : name)
  }
  private static func clean(_ name: String) -> String {
    String(name.trimmingCharacters(in: CharacterSet(charactersIn: " \"“”:")).prefix(120))
  }

  // MARK: Saying it

  /// “⇧-click “Report””. `names` are the places in order.
  public func words(_ names: [String], _ tense: Tense = .now) -> String {
    let marks = keys.map(\.mark).joined()
    let held = marks.isEmpty ? "" : marks + "-"
    let shown = names.filter { !$0.isEmpty }.map { "“" + $0 + "”" }
    let place = shown.first ?? "that spot"
    func form(_ now: String, _ going: String, _ done: String) -> String {
      let word = tense == .now ? now : tense == .going ? going : done
      return held.isEmpty ? word : held + word.prefix(1).lowercased() + word.dropFirst()
    }
    switch kind {
    case .click: return form("Click ", "Clicking ", "Clicked ") + place
    case .double: return form("Double-click ", "Double-clicking ", "Double-clicked ") + place
    case .triple: return form("Triple-click ", "Triple-clicking ", "Triple-clicked ") + place
    case .right: return form("Right-click ", "Right-clicking ", "Right-clicked ") + place
    case .middle: return form("Middle-click ", "Middle-clicking ", "Middle-clicked ") + place
    case .hold: return form("Hold ", "Holding ", "Held ") + place
    case .hover: return form("Hover over ", "Hovering over ", "Hovered over ") + place
    case .drag:
      let last = names.last.map { $0.isEmpty ? "that spot" : "“" + $0 + "”" } ?? "that spot"
      return form("Drag ", "Dragging ", "Dragged ") + (names.first.map { $0.isEmpty ? "that spot" : "“" + $0 + "”" } ?? "that spot") + " to " + last
    case .wheel(let across, let down):
      let way = across > 0 ? "left" : across < 0 ? "right" : down > 0 ? "up" : "down"
      return form("Scroll ", "Scrolling ", "Scrolled ") + way + (shown.first.map { " at " + $0 } ?? "")
    }
  }
}

extension HeldKey {
  init?(spoken raw: String) {
    switch raw.lowercased().trimmingCharacters(in: .whitespaces) {
    case "cmd", "command", "⌘": self = .command
    case "shift", "⇧": self = .shift
    case "opt", "option", "alt", "⌥": self = .option
    case "ctrl", "control", "⌃": self = .control
    default: return nil
    }
  }
  var mark: String {
    switch self {
    case .command: return "⌘"
    case .option: return "⌥"
    case .control: return "⌃"
    case .shift: return "⇧"
    }
  }
}

/// The way the pointer takes in a drag. Apps only notice one that starts small and passes through the middle.
public enum DragPath {
  /// Where the pointer goes next, one place for each sixtieth of a second, without the start and with the end.
  /// It starts slowly, so the app sees that something is picked up, and slows down before it lets go.
  public static func points(from start: CGPoint, to end: CGPoint) -> [CGPoint] {
    let distance = Double(hypot(end.x - start.x, end.y - start.y))
    guard distance > 0.5 else { return [end] }
    let count = min(max(Int(distance / 14), 14), 90)
    return (1...count).map { step in
      let t = Double(step) / Double(count)
      let eased = t * t * (3 - 2 * t)
      return step == count ? end : CGPoint(x: start.x + (end.x - start.x) * eased, y: start.y + (end.y - start.y) * eased)
    }
  }
}

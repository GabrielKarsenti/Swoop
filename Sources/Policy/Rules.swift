import CoreGraphics
import Foundation

public struct Control: Codable, Equatable, Sendable {
  public var id: Int
  public var role: String
  public var label: String
  public init(_ id: Int, _ role: String, _ label: String) {
    self.id = id
    self.role = role
    self.label = label
  }
}

public enum SwoopAction: Equatable, Sendable {
  case open(String)
  case tile(String)
  case scroll(Int)
  case press(Int)
  case focus(Int)
  case insert(String)
  case browse(URL)
  case menu(MenuOperation)
  case restore
  /// Put the cursor in a text box and type what the user says there.
  case dictate
  case bookmark(String)
  case key(Key)
  /// A spot found by looking, with its description.
  case click(String)
  /// Anything else a mouse does. The names are the ones that count: what is clicked, or where a drag lets go.
  case mouse(MouseStep.Kind, [String])
  case pick([String])
  /// A project folder or note from Swoop's memory.
  case reveal(URL)
  /// Send what is in the box, after the user says “send it”.
  case send
  case guide, answer
  public var summary: String {
    switch self {
    case .open(let bundle): return "Open " + (Rules.apps[bundle] ?? "unknown app")
    case .tile(let direction): return "Move window " + direction
    case .scroll(let delta): return delta > 0 ? "Scroll up" : "Scroll down"
    case .press: return "Press control"
    case .focus: return "Focus field"
    case .insert: return "Insert text"
    case .browse: return "Open website"
    case .menu(let operation): return operation.rawValue
    case .restore: return "Restore window"
    case .dictate: return "Type as you speak"
    case .bookmark(let name): return "Open bookmark " + name
    case .key(let key): return "Press " + key.title
    case .click(let name): return "Click “" + name + "”"
    case .mouse(let kind, let names): return MouseStep(kind, []).words(names)
    case .pick(let path): return "Choose " + (path.last ?? "")
    case .reveal(let url): return "Open " + url.deletingPathExtension().lastPathComponent
    case .send: return "Send"
    case .guide: return "Show target"
    case .answer: return "Answer locally"
    }
  }
}

public enum Rules {
  public static let apps = [
    "com.apple.finder": "Finder", "com.apple.Preview": "Preview",
    "com.apple.TextEdit": "TextEdit", "com.apple.calculator": "Calculator",
    "com.apple.Notes": "Notes", "com.apple.Safari": "Safari",
    "com.google.Chrome": "Chrome", "com.apple.dt.Xcode": "Xcode",
    "com.autodesk.fusion360": "Fusion", "com.goodnotesapp.x": "Goodnotes",
  ]
  // Only these built-in apps have any buttons eligible for unattended navigation.
  public static let localApps: Set<String> = [
    "com.apple.finder", "com.apple.Preview", "com.apple.TextEdit", "com.apple.calculator",
  ]
  public static let simpleActions: [SwoopAction] = [
    .tile("left"), .tile("right"), .tile("center"), .tile("maximize"), .scroll(1), .scroll(-1),
  ]
  /// “The one from Maya”: the only listed line that holds the words that matter.
  public static func row(_ text: String, in controls: [Control]) -> Int? {
    let filler: Set<String> = [
      "the", "one", "from", "about", "called", "named", "that", "says", "with", "email", "message",
      "mail", "row", "item", "file", "note", "to", "my", "a", "an", "in", "of", "for", "s",
      // “whatever Maya sent me”
      "whatever", "thing", "stuff", "sent", "wrote", "gave", "got", "me", "us", "i", "it", "by",
    ]
    let words = normal(text).split(separator: " ").map(String.init).filter { !filler.contains($0) }
    guard !words.isEmpty else { return nil }
    var found = [(id: Int, label: String)]()
    for item in controls where ["AXRow", "AXCell", "AXStaticText", "AXLink"].contains(item.role) {
      let label = normal(item.label)
      let own = Set(label.split(separator: " ").map(String.init))
      guard words.allSatisfy(own.contains) else { continue }
      // A row and the text inside it are the same thing.
      if found.contains(where: { $0.label.contains(label) || label.contains($0.label) }) { continue }
      found.append((item.id, label))
    }
    return found.count == 1 ? found[0].id : nil
  }
  public static func normal(_ raw: String) -> String {
    raw.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
  }
  public static func direct(_ text: String) -> SwoopAction? {
    var phrase = normal(text)
    if phrase.hasPrefix("please ") { phrase = String(phrase.dropFirst(7)) }
    for (id, name) in apps {
      for verb in ["open ", "show ", "launch ", "switch to "] where phrase == verb + normal(name) {
        return .open(id)
      }
    }
    if ["scroll up", "page up"].contains(phrase) { return .scroll(1) }
    if ["scroll down", "page down"].contains(phrase) { return .scroll(-1) }
    for side in ["left", "right", "center"] {
      if [
        "move window " + side, "move this window to the " + side, "move the window to the " + side,
        "tile " + side, "snap " + side, side + " window", "tile it " + side,
        "move it " + side, "move it to the " + side, "move the window " + side,
        "move this window " + side, "move window to the " + side, "snap it " + side,
        "put it on the " + side, "put this window on the " + side,
      ].contains(phrase) {
        return .tile(side)
      }
    }
    if [
      "maximize window", "maximize this window", "maximize the window", "maximize it",
      "fill screen", "maximize",
    ].contains(
      phrase)
    {
      return .tile("maximize")
    }
    return nil
  }
  public static func isStop(_ text: String) -> Bool {
    var words = normal(text).split(separator: " ").map(String.init)
    // “No, stop”, “wait, stop” and “stop, stop, stop” too.
    while let first = words.first, words.count > 1, ["please", "swoop", "ok", "okay", "no", "wait", "hey", "whoa", "oh", "now"].contains(first) || first == "stop" && words[1] == "stop" { words.removeFirst() }
    while let last = words.last, words.count > 1, ["please", "swoop", "ok", "okay", "now", "immediately"].contains(last) { words.removeLast() }
    return [
      "stop", "cancel", "never mind", "nevermind", "stop it", "stop that",
      "cancel that", "cancel it", "cancel this", "stop the chat", "stop chatting", "end the chat", "stop this chat",
      "stop this", "stop working", "abort", "stop right there", "stop right", "stop there", "stop for now", "stop doing that", "stop doing this", "stop what you re doing",
      "stop the task", "cancel the task", "stop this task", "cancel this task", "stop the request", "cancel the request", "stop this request", "cancel this request", "cancel my request", "stop the whole thing", "cancel the whole thing",
    ].contains(words.joined(separator: " ")) || stopsAll(text)
  }
  /// “Stop everything”: not only the request, but also what Swoop keeps doing next to it.
  public static func stopsAll(_ text: String) -> Bool {
    normal(text).range(of: #"^(?:(?:please|swoop|ok|okay|no|wait|hey|now) )*(?:stop|cancel) (?:everything|it all|all of (?:it|that|this))(?: (?:now|please|swoop))*$"#, options: .regularExpression) != nil
  }
  public static func exact(_ text: String, _ controls: [Control]) -> Int? {
    var phrase = normal(text)
    for prefix in ["click on ", "click ", "press ", "highlight ", "show me ", "find ", "where is "]
    where phrase.hasPrefix(prefix) {
      phrase = String(phrase.dropFirst(prefix.count))
      break
    }
    for prefix in ["go to ", "take me to ", "navigate to "] where phrase.hasPrefix(prefix) {
      phrase = String(phrase.dropFirst(prefix.count))
      break
    }
    if phrase.hasPrefix("the ") { phrase = String(phrase.dropFirst(4)) }
    if phrase.hasSuffix(" button") { phrase = String(phrase.dropLast(7)) }
    guard !phrase.isEmpty else { return nil }
    let aliases = [
      "following page": "next page", "page after this": "next page",
      "prior page": "previous page", "preceding page": "previous page",
      "make this larger": "zoom in", "make this smaller": "zoom out",
      "original scale": "actual size", "show at original scale": "actual size",
    ]
    let label = aliases[phrase] ?? phrase
    let found = controls.filter { normal($0.label) == label }
    return found.count == 1 ? found[0].id : nil
  }
  private static let filler: Set<String> = [
    "the", "a", "an", "my", "new", "to", "in", "on", "of", "it", "this", "that", "open", "show",
    "please", "and", "for", "with", "from", "button", "tab", "page", "window", "app", "go",
    "switch", "launch", "bring", "up", "select", "choose", "turn", "off", "me", "check", "view",
    "start", "create", "add", "mark", "as", "by", "at", "is",
  ]
  /// A control may stand in for a request only if they share a meaningful word.
  /// A misheard app name then finds nothing instead of pressing a guess.
  public static func related(_ text: String, _ label: String) -> Bool {
    let words = Set(normal(text).split(separator: " ").map(String.init)).subtracting(filler)
    return !words.isDisjoint(with: normal(label).split(separator: " ").map(String.init))
  }
  // Positive list of native navigation buttons. The planner cannot supply a raw label, URL, script or key event.
  public static func canPress(_ item: Control, in bundle: String) -> Bool {
    guard item.role == "AXButton", item.id > 0 else { return false }
    let allowed: [String: Set<String>] = [
      "com.apple.finder": [
        "back", "forward", "go back", "go forward", "icon view", "list view", "column view",
        "gallery view", "show sidebar", "hide sidebar", "search",
      ],
      "com.apple.Preview": [
        "next page", "previous page", "go to next page", "go to previous page", "zoom in",
        "zoom out", "actual size", "show sidebar", "hide sidebar", "thumbnails",
      ],
      "com.apple.TextEdit": ["zoom in", "zoom out"],
      "com.apple.calculator": Set(
        (0...9).map { String($0) } + [
          "add", "subtract", "multiply", "divide", "equals", "decimal", "clear", "all clear",
        ]),
    ]
    return allowed[bundle]?.contains(normal(item.label)) == true
  }
  // Baseline for simple trusted native controls. Expanded actions pass through ActionPolicy.
  public static func permits(_ action: SwoopAction, bundle: String, controls: [Control]) -> Bool {
    switch action {
    case .open(let id): return apps[id] != nil
    case .tile, .scroll: return localApps.contains(bundle) && simpleActions.contains(action)
    case .press(let id):
      let matches = controls.filter { $0.id == id }
      return matches.count == 1 && canPress(matches[0], in: bundle)
    case .answer, .guide, .insert, .browse, .menu, .restore, .focus, .dictate,
      .bookmark, .key, .click, .mouse, .pick, .reveal, .send:
      return false
    }
  }
}

/// Never guess between several documents. Select by the foreground AX frame, or the sole shareable window.
public struct WindowCandidate: Sendable {
  public var id: UInt32
  public var pid: Int32
  public var frame: CGRect
  public var layer: Int
  public init(id: UInt32, pid: Int32, frame: CGRect, layer: Int) {
    self.id = id
    self.pid = pid
    self.frame = frame
    self.layer = layer
  }
  public static func select(_ candidates: [WindowCandidate], pid: Int32, focused: CGRect?)
    -> UInt32?
  {
    let visible = candidates.filter {
      $0.pid == pid && $0.layer == 0 && $0.frame.size.width > 100 && $0.frame.size.height > 80
    }
    if let focused {
      let aligned = visible.filter { c in
        abs(c.frame.origin.x - focused.origin.x) < 8 && abs(c.frame.origin.y - focused.origin.y) < 8
          && abs(c.frame.size.width - focused.size.width) < 12
          && abs(c.frame.size.height - focused.size.height) < 12
      }
      if aligned.count == 1 { return aligned[0].id }
      return nil
    }
    return visible.count == 1 ? visible[0].id : nil
  }
  /// Full-screen browsers draw one window as several. Return the pieces only when they
  /// belong to this app, stay inside its focused window and nearly fill it.
  public static func pieces(_ candidates: [WindowCandidate], pid: Int32, focused: CGRect)
    -> [WindowCandidate]
  {
    guard focused.width > 100, focused.height > 80 else { return [] }
    let edge = focused.insetBy(dx: -2, dy: -2)
    let parts = candidates.filter { $0.pid == pid && $0.layer == 0 && edge.contains($0.frame) }
    var covered = 0
    for x in 0..<20 {
      for y in 0..<20 {
        let point = CGPoint(
          x: focused.minX + focused.width * (CGFloat(x) + 0.5) / 20,
          y: focused.minY + focused.height * (CGFloat(y) + 0.5) / 20)
        if parts.contains(where: { $0.frame.contains(point) }) { covered += 1 }
      }
    }
    return covered >= 360 ? parts : []
  }
}

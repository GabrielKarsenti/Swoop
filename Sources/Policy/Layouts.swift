import CoreGraphics
import Foundation

/// What the user's main apps call their controls, so the words people use find them.
public enum Layouts {
  private struct Layout {
    let bundles: Set<String>
    /// Labels of the main box, best first.
    let boxes: [String]
    let names: [String: [String]]
  }
  private static let chats: [String: [String]] = [
    "new chat": ["new chat", "new conversation", "start new chat", "new thread", "new task", "new session"],
    "new session": ["new session", "new chat", "new task", "new conversation"],
    "sidebar": [
      "toggle sidebar", "open sidebar", "close sidebar", "show sidebar", "hide sidebar",
      "expand sidebar", "collapse sidebar",
    ],
    "search": ["search", "search chats", "search chats and projects"],
    "chats": ["chats", "recents", "all chats", "chat history", "history"],
    "projects": ["projects", "all projects"],
    "attach": ["add files connectors and more", "add photos files", "add files and more", "open menu"],
    "model": ["model selector", "select model", "choose model", "switch model"],
  ]
  private static let all = [
    Layout(
      bundles: ["com.anthropic.claudefordesktop"],
      boxes: [
        "write your prompt to claude", "reply to claude", "how can i help you today", "reply",
        "message claude", "prompt", "describe a task",
      ],
      names: chats.merging([
        "code": ["code", "claude code"], "cowork": ["cowork"], "artifacts": ["artifacts"],
        "customize": ["customize"],
      ]) { a, _ in a }),
    Layout(
      bundles: ["com.openai.codex", "com.openai.chat", "com.openai.atlas"],
      boxes: [
        "chat with chatgpt", "message chatgpt", "ask anything", "ask for follow up changes",
        "ask codex anything", "prompt", "message",
      ],
      names: chats.merging([
        "library": ["library"], "codex": ["codex"], "gpts": ["gpts", "explore gpts"],
      ]) { a, _ in a }),
    Layout(
      bundles: ["com.google.Chrome"],
      boxes: [],
      names: [
        "address bar": ["address and search bar"], "url bar": ["address and search bar"],
        "search bar": ["address and search bar"], "bookmarks": ["all bookmarks", "bookmarks"],
        "bookmark this": ["bookmark this tab"], "extensions": ["extensions"],
        "downloads": ["downloads"], "menu": ["chrome", "customize and control google chrome"],
        "new tab": ["new tab"], "reload": ["reload", "reload this page"],
        "tab search": ["search tabs"], "side panel": ["side panel"],
      ]),
    Layout(
      bundles: ["com.apple.MobileSMS"], boxes: ["message", "imessage", "text message"],
      names: ["new message": ["compose", "new message"], "search": ["search"]]),
  ]
  private static func layout(_ bundle: String) -> Layout? {
    all.first { $0.bundles.contains(bundle) }
  }
  /// “Start a new session” without the words around the button's own name.
  public static func bare(_ raw: String) -> String {
    var words = Rules.normal(raw).split(separator: " ").map(String.init)
    let filler: Set<String> = ["open", "click", "press", "go", "to", "on", "the", "a", "an", "my", "start", "begin", "create", "make"]
    while words.count > 1, filler.contains(words[0]) { words.removeFirst() }
    while words.count > 1, words.last == "button" { words.removeLast() }
    return words.joined(separator: " ")
  }
  /// Labels that mean what the user said in this app.
  public static func labels(for raw: String, in bundle: String) -> [String] {
    var words = Rules.normal(raw).split(separator: " ").map(String.init)
    let filler: Set<String> = [
      "open", "show", "click", "press", "on", "the", "my", "go", "to", "a", "start", "hide", "close",
      "toggle", "button", "create",
    ]
    while words.count > 1, filler.contains(words[0]) { words.removeFirst() }
    while words.count > 1, words.last == "button" { words.removeLast() }
    let phrase = words.joined(separator: " ")
    let layout = layout(bundle)
    if ["prompt", "message", "chat box", "message box", "prompt box"].contains(phrase),
      let boxes = layout?.boxes, !boxes.isEmpty
    {
      return boxes
    }
    return layout?.names[phrase] ?? []
  }
  /// Every name worth remembering a place for in this app.
  public static func names(in bundle: String) -> [String] {
    guard let layout = layout(bundle) else { return [] }
    return layout.names.keys.sorted() + (layout.boxes.isEmpty ? [] : ["prompt", "message"])
  }

  public struct Box: Sendable {
    public let role, label: String
    public let frame: CGRect
    public let focused: Bool
    public init(role: String, label: String, frame: CGRect, focused: Bool) {
      self.role = role
      self.label = label
      self.frame = frame
      self.focused = focused
    }
  }
  private static let searching: Set<String> = ["search", "address", "url", "bar"]
  /// How well a text box fits. The place for a prompt is the large box low in the window.
  public static func score(_ box: Box, field: String?, window: CGRect, bundle: String) -> Int {
    let label = Rules.normal(box.label)
    let words = Set(label.split(separator: " ").map(String.init))
    let wanted = field.map(Rules.normal) ?? ""
    let find = searching.contains(wanted)
    var score = 0
    let address = label.contains("address and search")
    let search = address || words.contains("search") || box.role == "AXSearchField"
    if find { score += search ? 70 : -30 } else if search { score -= 60 }
    if address, wanted == "address" || wanted == "url" { score += 30 }
    if !find, let known = layout(bundle)?.boxes.firstIndex(where: { label.hasPrefix($0) }) {
      score += 60 - known
    }
    if !wanted.isEmpty, words.contains(wanted) { score += 45 }
    if ["prompt", "message", "chat", "reply"].contains(wanted),
      !words.isDisjoint(with: ["prompt", "message", "reply", "ask", "chat", "write"])
    {
      score += 25
    }
    if wanted == "subject" || wanted == "title", !words.contains(wanted) { score -= 25 }
    if box.role == "AXTextArea" { score += 20 }
    if box.focused { score += wanted.isEmpty ? 80 : 18 }
    if window.height > 0, window.width > 0 {
      if !find, box.frame.midY > window.midY { score += 8 }
      score += Int(12 * min(1, box.frame.width / window.width))
    }
    return score
  }
}

/// Remembers where controls were, so the next time Swoop can look there first.
/// A remembered place is only a guess: its name is checked before anything is pressed.
public struct LayoutMemory: Codable, Equatable, Sendable {
  public struct Spot: Codable, Equatable, Sendable {
    public let role, label: String
    /// Distance from the left and top, and the window size it was seen in.
    let x, y, width, height: Double
    var hits: Int
    var used: Date
  }
  public private(set) var spots = [String: Spot]()
  public static let limit = 400
  public init() {}

  private static func key(_ said: String, _ bundle: String) -> String {
    bundle + "|" + Rules.normal(said)
  }
  public func spot(_ said: String, in bundle: String) -> Spot? { spots[Self.key(said, bundle)] }

  public mutating func learn(
    _ said: String, in bundle: String, role: String, label: String, at rect: CGRect,
    window: CGRect, date: Date = Date()
  ) {
    let phrase = Rules.normal(said)
    // Long or private-looking names don't belong in a layout file.
    guard !phrase.isEmpty, phrase.count <= 40, phrase.split(separator: " ").count <= 4,
      label.count <= 60, Lessons.savable(label),
      Lessons.savable(said), window.width > 0, window.height > 0
    else { return }
    let old = spots[Self.key(said, bundle)]
    spots[Self.key(said, bundle)] = Spot(
      role: role, label: label, x: rect.midX - window.minX, y: rect.midY - window.minY,
      width: window.width, height: window.height, hits: (old?.hits ?? 0) + 1, used: date)
    if spots.count > Self.limit, let oldest = spots.min(by: { $0.value.used < $1.value.used }) {
      spots[oldest.key] = nil
    }
  }
  /// A whole sentence isn't the name of a button.
  public mutating func tidy() {
    spots = spots.filter { key, _ in
      (key.split(separator: "|").last?.split(separator: " ").count ?? 9) <= 4
    }
  }
  public mutating func forget(_ said: String, in bundle: String) {
    spots[Self.key(said, bundle)] = nil
  }
  /// Where to look now. Toolbars and sidebars keep their distance from an edge when a
  /// window is resized. Other controls move in proportion.
  public static func places(_ spot: Spot, in window: CGRect) -> [CGPoint] {
    let xs = [spot.x, window.width - (spot.width - spot.x), spot.x / spot.width * window.width]
    let ys = [spot.y, window.height - (spot.height - spot.y), spot.y / spot.height * window.height]
    var points = [CGPoint]()
    for y in ys {
      for x in xs {
        let point = CGPoint(x: window.minX + x, y: window.minY + y)
        if window.contains(point),
          !points.contains(where: { abs($0.x - point.x) < 3 && abs($0.y - point.y) < 3 })
        {
          points.append(point)
        }
      }
    }
    return points
  }
}

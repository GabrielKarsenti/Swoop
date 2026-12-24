import Foundation

/// “Press Pause in Spotify in the background”: one button in an app that stays where it is.
public struct Backstage: Equatable, Sendable {
  public let thing: String
  public let app: String
  public init(_ thing: String, in app: String) {
    self.thing = thing
    self.app = app
  }

  private static let mark =
    #"(?:(?:but|and)\s+)?(?:in the background|without (?:switching(?: apps| windows| to it)?|opening it|leaving (?:this|here)(?: app| window)?|bringing it (?:up|forward|to the front)))"#
  private static let edges = [#"[,\s]+"# + mark + #"[.!?\s]*$"#, #"^\s*"# + mark + #"[,\s]+"#]
  private static let presses = ["click on ", "click ", "press ", "tap ", "hit "]
  private static let media: Set<String> = ["play", "pause", "mute", "unmute"]

  /// Only a request to press something. “Write that it runs in the background” is not one.
  public static func parse(_ raw: String) -> Backstage? {
    guard raw.count <= 160,
      let edge = edges.lazy.compactMap({ raw.range(of: $0, options: [.regularExpression, .caseInsensitive]) }).first
    else { return nil }
    var text = trim(raw.replacingCharacters(in: edge, with: ""))
    var place: String?
    // “In Spotify, press Pause”
    if text.lowercased().hasPrefix("in ") {
      let words = text.split(separator: " ").map(String.init)
      guard let verb = words.indices.dropFirst(2).first(where: { acts(words[$0]) }) else { return nil }
      place = trim(words[1..<verb].joined(separator: " "))
      text = words[verb...].joined(separator: " ")
    }
    guard let first = text.split(separator: " ").first, acts(String(first)) else { return nil }
    if place == nil {
      let words = text.split(separator: " ").map(String.init)
      if let part = Router.split(text), !bare(part.thing).isEmpty {
        (text, place) = (part.thing, part.app)
      } else if media.contains(words[0].lowercased()), (2...4).contains(words.count) {
        // “Pause Spotify”
        (text, place) = (words[0], words.dropFirst().joined(separator: " "))
      }
    }
    guard let place, case let app = Sites.name(place), !app.isEmpty, case let thing = bare(text), !thing.isEmpty
    else { return nil }
    return Backstage(thing, in: app)
  }
  /// The one button this names. Nothing close to it counts, since nobody is watching.
  public func pick(from controls: [Control]) -> Int? {
    let buttons = controls.filter { ActionPolicy.buttons.contains($0.role) }
    if let found = Rules.exact(thing, buttons) { return found }
    // “Toggle shuffle” is the button called “Shuffle”.
    let words = thing.split(separator: " ")
    guard words.count > 1, Router.controls.contains(words[0].lowercased()) else { return nil }
    return Rules.exact(words.dropFirst().joined(separator: " "), buttons)
  }

  private static func acts(_ word: String) -> Bool {
    let word = word.lowercased()
    return Router.controls.contains(word) || presses.contains(word + " ")
  }
  private static func bare(_ text: String) -> String {
    for press in presses where (text + " ").lowercased().hasPrefix(press) { return trim(String(text.dropFirst(press.count))) }
    return trim(text)
  }
  private static func trim(_ text: String) -> String {
    text.trimmingCharacters(in: CharacterSet(charactersIn: ",.!? \n"))
  }
}
